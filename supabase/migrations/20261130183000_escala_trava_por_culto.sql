-- =====================================================================
-- Escala: a trava do "Quero esta vaga" passa a ser por CULTO (30/11/2026)
--   • Pode servir de manhã e à noite no mesmo dia, se quiser.
--   • Não pode pegar duas vagas no mesmo culto (outra sala ou função).
--   • minha_escala: 'dia_ocupado' vira 'culto_ocupado'.
--   • A geração automática continua seguindo a regra "uma vaga por dia".
-- =====================================================================

create or replace function public.pegar_vaga(p_item uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i record; v_vol uuid; v_nome text;
begin
  select id into v_vol from public.voluntarias
   where id in (select private.minhas_voluntarias()) and departamento_id = private.dept_kids() limit 1;
  if v_vol is null then raise exception 'Só voluntárias do Fonte Kids podem pegar vagas'; end if;
  -- uma vaga de cada vez por voluntária (evita pegar duas no mesmo culto com dois toques)
  perform pg_advisory_xact_lock(hashtext('pegar_vaga:' || v_vol::text));
  select ei.*, c.data, c.horario, c.cancelado, c.id as cid into i
    from public.escala_itens ei
    join public.escalas e on e.id = ei.escala_id and e.status = 'publicada'
    join public.cultos c on c.id = ei.culto_id
   where ei.id = p_item for update of ei;
  if i.id is null then raise exception 'Vaga não encontrada'; end if;
  if i.voluntaria_id is not null or i.nome_livre is not null then raise exception 'Essa vaga acabou de ser preenchida'; end if;
  if i.funcao = 'lider_culto' then raise exception 'Essa vaga só pode ser preenchida pela liderança'; end if;
  if i.cancelado or i.data < private.hoje() then raise exception 'Esse culto já passou ou foi cancelado'; end if;
  if i.funcao = 'professora' and not private.esc_pode_liderar(v_vol) then
    raise exception 'Esta vaga é de professora(o). Escolha uma vaga de auxiliar.';
  end if;
  -- não pode estar em duas vagas do MESMO culto (manhã e noite do mesmo dia pode)
  if exists (select 1 from public.escala_itens o where o.voluntaria_id = v_vol and o.culto_id = i.culto_id) then
    raise exception 'Você já está escalada neste culto. Não dá para pegar duas vagas no mesmo culto.';
  end if;
  update public.escala_itens set voluntaria_id = v_vol, nome_livre = null, resposta = 'ciente', respondido_em = now()
   where id = p_item;
  select p.nome into v_nome from public.voluntarias v join public.pessoas p on p.id = v.pessoa_id where v.id = v_vol;
  perform private.avisar_lideranca_kids('Vaga preenchida pela voluntária',
    coalesce(private.primeiro_ultimo(v_nome), 'Uma voluntária') || ' pegou a vaga de '
      || to_char(i.data, 'DD/MM') || ' às ' || private.esc_hora(i.horario) || ' · '
      || private.esc_nome_sala(i.cid, i.sala_id) || '.',
    '#/escala?mes=' || to_char(i.data, 'YYYY-MM'), 'escala');
end $$;

create or replace function public.minha_escala()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_vols uuid[] := array(select private.minhas_voluntarias()); v_prox date; v_resp boolean; v_lim jsonb;
  v_esc_prox public.escalas; v_hoje date := private.hoje();
begin
  if cardinality(v_vols) = 0 then raise exception 'Sem permissão'; end if;
  v_prox := (date_trunc('month', v_hoje) + interval '1 month')::date;
  v_esc_prox := private.esc_do_mes(v_prox);
  v_resp := exists (select 1 from public.indisponibilidade_respostas r where r.voluntaria_id = any (v_vols) and r.mes = v_prox);
  v_lim := private.esc_regra('dia_limite_indisponibilidade');
  return jsonb_build_object(
    'dias_prazo', private.esc_dias_prazo(),
    'minhas', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', i.id, 'culto_id', c.id, 'data', c.data, 'horario', to_char(c.horario, 'HH24:MI'), 'hora', private.esc_hora(c.horario),
               'culto', c.nome, 'cancelado', c.cancelado, 'funcao', i.funcao, 'cobrindo_lider', i.cobrindo_lider,
               'sala', case when i.sala_id is null then 'Líder do culto' else private.esc_nome_sala(c.id, i.sala_id) end,
               'resposta', i.resposta,
               'prazo', private.esc_prazo(c.data),
               'pode_desistir', v_hoje <= private.esc_prazo(c.data),
               'prazo_vencido', i.resposta <> 'ciente' and v_hoje > private.esc_prazo(c.data),
               'colegas', (select coalesce(jsonb_agg(jsonb_build_object('nome', coalesce(p.nome, o.nome_livre), 'funcao', o.funcao)
                                   order by o.funcao, coalesce(p.nome, o.nome_livre)), '[]'::jsonb)
                           from public.escala_itens o
                           left join public.voluntarias ov on ov.id = o.voluntaria_id
                           left join public.pessoas p on p.id = ov.pessoa_id
                           where o.culto_id = i.culto_id and o.id <> i.id
                             and (o.sala_id = i.sala_id or o.funcao = 'lider_culto')
                             and (o.voluntaria_id is not null or o.nome_livre is not null)))
             order by c.data, c.horario), '[]'::jsonb)
      from public.escala_itens i
      join public.escalas e on e.id = i.escala_id and e.status = 'publicada'
      join public.cultos c on c.id = i.culto_id
      where i.voluntaria_id = any (v_vols) and c.data >= v_hoje),
    'abertas', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', i.id, 'data', c.data, 'horario', to_char(c.horario, 'HH24:MI'), 'hora', private.esc_hora(c.horario),
               'culto', c.nome, 'funcao', i.funcao, 'sala', private.esc_nome_sala(c.id, i.sala_id),
               -- já tem vaga neste culto: o app mostra o botão travado
               'culto_ocupado', exists (select 1 from public.escala_itens o
                                        where o.voluntaria_id = any (v_vols) and o.culto_id = c.id))
             order by c.data, c.horario), '[]'::jsonb)
      from public.escala_itens i
      join public.escalas e on e.id = i.escala_id and e.status = 'publicada' and e.departamento_id = private.dept_kids()
      join public.cultos c on c.id = i.culto_id and not c.cancelado
      where i.voluntaria_id is null and i.nome_livre is null and i.funcao <> 'lider_culto' and c.data >= v_hoje),
    -- meses em que a liderança pediu a indisponibilidade (escala ainda em rascunho)
    'pedidos', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'mes', e.mes_referencia, 'nome_mes', private.esc_nome_mes(e.mes_referencia),
               'prazo', e.prazo_indisponibilidade,
               'respondeu', exists (select 1 from public.indisponibilidade_respostas r
                                    where r.voluntaria_id = any (v_vols) and r.mes = e.mes_referencia))
             order by e.mes_referencia), '[]'::jsonb)
      from public.escalas e
      where e.departamento_id = private.dept_kids() and e.status = 'rascunho'
        and e.indisponibilidade_pedida_em is not null
        and e.mes_referencia >= date_trunc('month', v_hoje)::date),
    'indisponibilidade', jsonb_build_object(
      'mes', v_prox, 'nome_mes', private.esc_nome_mes(v_prox), 'respondeu', v_resp,
      'aberta', v_esc_prox.id is null or v_esc_prox.status = 'rascunho',
      'dia_limite', case when jsonb_typeof(v_lim) = 'number' then (v_lim)::int end)
  );
end $$;
