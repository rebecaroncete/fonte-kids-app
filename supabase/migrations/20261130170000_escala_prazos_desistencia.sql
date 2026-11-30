-- =====================================================================
-- Escala: prazos de confirmação e desistência (30/11/2026)
--   • Prazo = 5 dias antes do culto (culto no dia 7 → até o dia 2, 23h59).
--   • "Não poderei" só até o prazo e com motivo; o motivo vai para a
--     liderança (sino) e fica no histórico de desistências.
--     Depois do prazo: o banco recusa e o app pede para falar com a liderança.
--   • "Ciente" continua valendo depois do prazo (a liderança vê em vermelho).
--   • "Quero esta vaga": nunca duas vagas no mesmo dia (qualquer culto,
--     sala ou função), sem depender da regra "uma vaga por dia".
--   • confirmacoes_pendentes(): quem ainda não deu Ciente (liderança).
--   • historico_desistencias(): desistências com motivo (liderança).
-- =====================================================================

alter table public.escala_recusas
  add column if not exists motivo text,
  add column if not exists faltavam_dias int;
alter table public.escala_recusas
  drop constraint if exists escala_recusas_motivo_tamanho;
alter table public.escala_recusas
  add constraint escala_recusas_motivo_tamanho check (motivo is null or char_length(motivo) <= 500);

-- Dias de antecedência do prazo (Ciente e desistência)
create or replace function private.esc_dias_prazo()
returns int language sql immutable set search_path = '' as $$ select 5 $$;

-- Último dia para confirmar/desistir de um culto
create or replace function private.esc_prazo(p_data date)
returns date language sql immutable set search_path = '' as $$
  select p_data - private.esc_dias_prazo()
$$;

-- ---------------------------------------------------------------------
-- responder_escala: agora com motivo (obrigatório para "recusado")
-- ---------------------------------------------------------------------
drop function if exists public.responder_escala(uuid, public.resposta_escala);

create or replace function public.responder_escala(p_item uuid, p_resposta public.resposta_escala, p_motivo text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i record; v_nome text; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if p_resposta = 'pendente' then raise exception 'Resposta inválida'; end if;
  select ei.*, c.data, c.horario, c.id as cid into i
    from public.escala_itens ei
    join public.escalas e on e.id = ei.escala_id and e.status = 'publicada'
    join public.cultos c on c.id = ei.culto_id
   where ei.id = p_item and ei.voluntaria_id in (select private.minhas_voluntarias())
   for update of ei;
  if i.id is null then raise exception 'Item de escala não encontrado ou não pertence a você'; end if;
  if i.data < private.hoje() then raise exception 'Esse culto já passou'; end if;

  if p_resposta = 'ciente' then
    update public.escala_itens set resposta = 'ciente', respondido_em = now() where id = p_item;
    return;
  end if;

  -- desistência
  if private.hoje() > private.esc_prazo(i.data) then
    raise exception 'O prazo para desistir desta vaga já passou (até % dias antes do culto). Fale com a liderança.',
      private.esc_dias_prazo();
  end if;
  if char_length(v_motivo) < 3 then raise exception 'Escreva o motivo da desistência'; end if;
  if char_length(v_motivo) > 500 then raise exception 'Motivo muito longo (até 500 letras)'; end if;

  insert into public.escala_recusas (item_id, escala_id, culto_id, voluntaria_id, motivo, faltavam_dias)
  values (i.id, i.escala_id, i.cid, i.voluntaria_id, v_motivo, i.data - private.hoje());
  update public.escala_itens set voluntaria_id = null, resposta = 'pendente', respondido_em = null,
         cobrindo_lider = false
   where id = p_item;
  select p.nome into v_nome from public.voluntarias v join public.pessoas p on p.id = v.pessoa_id where v.id = i.voluntaria_id;
  perform private.avisar_lideranca_kids('Vaga liberada na escala',
    coalesce(private.primeiro_ultimo(v_nome), 'Uma voluntária') || ' não poderá servir em '
      || to_char(i.data, 'DD/MM') || ' às ' || private.esc_hora(i.horario) || ' · '
      || case when i.sala_id is null then 'Líder do culto' else private.esc_nome_sala(i.cid, i.sala_id) end
      || '. Motivo: ' || v_motivo,
    '#/escala?desistencias=1', 'escala');
end $$;

revoke all on function public.responder_escala(uuid, public.resposta_escala, text) from public, anon;
grant execute on function public.responder_escala(uuid, public.resposta_escala, text) to authenticated;

-- ---------------------------------------------------------------------
-- pegar_vaga: nunca duas vagas no mesmo dia
-- ---------------------------------------------------------------------
create or replace function public.pegar_vaga(p_item uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i record; v_vol uuid; v_nome text;
begin
  select id into v_vol from public.voluntarias
   where id in (select private.minhas_voluntarias()) and departamento_id = private.dept_kids() limit 1;
  if v_vol is null then raise exception 'Só voluntárias do Fonte Kids podem pegar vagas'; end if;
  -- uma vaga de cada vez por voluntária (evita pegar duas no mesmo dia com dois toques)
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
  if exists (
       select 1 from public.escala_itens o join public.cultos oc on oc.id = o.culto_id and not oc.cancelado
       join public.escalas oe on oe.id = o.escala_id and oe.status = 'publicada'
       where o.voluntaria_id = v_vol and oc.data = i.data) then
    raise exception 'Você já está escalada neste dia. Não dá para pegar duas vagas no mesmo dia.';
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

-- ---------------------------------------------------------------------
-- minha_escala: + prazo, pode_desistir, prazo_vencido e dia_ocupado
-- ---------------------------------------------------------------------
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
               -- já tem vaga neste dia: o app mostra o botão travado
               'dia_ocupado', exists (select 1 from public.escala_itens o
                                      join public.cultos oc on oc.id = o.culto_id and not oc.cancelado
                                      join public.escalas oe on oe.id = o.escala_id and oe.status = 'publicada'
                                      where o.voluntaria_id = any (v_vols) and oc.data = c.data))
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

-- ---------------------------------------------------------------------
-- Liderança: quem ainda não deu Ciente nos próximos dias
-- ---------------------------------------------------------------------
create or replace function public.confirmacoes_pendentes(p_dias int default 14)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_hoje date := private.hoje();
begin
  if not private.e_lider(private.dept_kids()) then raise exception 'Sem permissão'; end if;
  if p_dias is null or p_dias < 1 or p_dias > 40 then raise exception 'Período inválido'; end if;
  return jsonb_build_object(
    'dias_prazo', private.esc_dias_prazo(),
    'itens', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', i.id, 'data', c.data, 'hora', private.esc_hora(c.horario), 'culto', c.nome,
               'sala', case when i.sala_id is null then 'Líder do culto' else private.esc_nome_sala(c.id, i.sala_id) end,
               'funcao', i.funcao, 'nome', p.nome, 'telefone', p.telefone,
               'prazo', private.esc_prazo(c.data),
               'faltam_dias', c.data - v_hoje,
               'prazo_vencido', v_hoje > private.esc_prazo(c.data))
             order by c.data, c.horario, p.nome), '[]'::jsonb)
      from public.escala_itens i
      join public.escalas e on e.id = i.escala_id and e.status = 'publicada' and e.departamento_id = private.dept_kids()
      join public.cultos c on c.id = i.culto_id and not c.cancelado
      join public.voluntarias v on v.id = i.voluntaria_id
      join public.pessoas p on p.id = v.pessoa_id
      where i.resposta = 'pendente' and c.data between v_hoje and v_hoje + p_dias));
end $$;

revoke all on function public.confirmacoes_pendentes(int) from public, anon;
grant execute on function public.confirmacoes_pendentes(int) to authenticated;

-- ---------------------------------------------------------------------
-- Liderança: histórico de desistências (com motivo)
-- ---------------------------------------------------------------------
create or replace function public.historico_desistencias(p_dias int default 90)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.e_lider(private.dept_kids()) then raise exception 'Sem permissão'; end if;
  if p_dias is null or p_dias < 1 or p_dias > 400 then raise exception 'Período inválido'; end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', r.id, 'em', r.em, 'data', c.data, 'hora', private.esc_hora(c.horario), 'culto', c.nome,
             'sala', case when ei.id is null then null when ei.sala_id is null then 'Líder do culto'
                          else private.esc_nome_sala(c.id, ei.sala_id) end,
             'funcao', ei.funcao, 'nome', p.nome, 'motivo', r.motivo, 'faltavam_dias', r.faltavam_dias,
             'preenchida', ei.voluntaria_id is not null or ei.nome_livre is not null)
           order by r.em desc), '[]'::jsonb)
    from public.escala_recusas r
    join public.escalas e on e.id = r.escala_id and e.departamento_id = private.dept_kids()
    join public.cultos c on c.id = r.culto_id
    left join public.escala_itens ei on ei.id = r.item_id
    left join public.voluntarias v on v.id = r.voluntaria_id
    left join public.pessoas p on p.id = v.pessoa_id
    where r.em >= now() - make_interval(days => p_dias));
end $$;

revoke all on function public.historico_desistencias(int) from public, anon;
grant execute on function public.historico_desistencias(int) to authenticated;
