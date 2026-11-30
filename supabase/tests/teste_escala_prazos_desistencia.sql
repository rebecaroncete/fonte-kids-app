-- =====================================================================
-- Teste: prazos da escala, desistência com motivo, trava de 2 vagas no
-- mesmo dia, confirmações pendentes e histórico (30/11/2026).
-- DADOS 100% FICTÍCIOS, dentro de um bloco DESFEITO no final: o resultado
-- aparece na mensagem de erro "RESULTADO DOS TESTES" (deve dar falhas: 0).
-- Usa cultos reais dos próximos dias só como data (nada fica salvo).
-- =====================================================================
do $teste$
declare
  u_lid uuid := gen_random_uuid(); u_v1 uuid := gen_random_uuid(); u_v2 uuid := gen_random_uuid();
  p_lid uuid; p_v1 uuid; p_v2 uuid; v1 uuid; v2 uuid;
  v_kids uuid; v_igreja uuid; v_sala uuid;
  c_perto record; c_longe record; c_mesmo_dia record;
  i_perto uuid; i_longe uuid; i_aberta1 uuid; i_aberta2 uuid;
  j jsonb; ok boolean; txt text;
  r text := ''; falhas int := 0;
begin
  select id, igreja_id into v_kids, v_igreja from public.departamentos where slug = 'kids';
  select id into v_sala from public.salas where departamento_id = v_kids order by idade_min desc limit 1;

  -- culto daqui a 0–4 dias (prazo vencido) e culto daqui a 5+ dias (ainda dá para desistir)
  select c.id, c.data, e.id as esc into c_perto from public.cultos c
    join public.escalas e on e.departamento_id = v_kids and e.mes_referencia = date_trunc('month', c.data)::date and e.status = 'publicada'
   where not c.cancelado and c.data between private.hoje() and private.hoje() + 4 order by c.data limit 1;
  select c.id, c.data, e.id as esc into c_longe from public.cultos c
    join public.escalas e on e.departamento_id = v_kids and e.mes_referencia = date_trunc('month', c.data)::date and e.status = 'publicada'
   where not c.cancelado and c.data between private.hoje() + 5 and private.hoje() + 30 order by c.data limit 1;
  select c.id, c.data, e.id as esc into c_mesmo_dia from public.cultos c
    join public.escalas e on e.departamento_id = v_kids and e.mes_referencia = date_trunc('month', c.data)::date and e.status = 'publicada'
   where not c.cancelado and c.data = c_longe.data and c.id <> c_longe.id limit 1;
  if c_longe.id is null then raise exception 'Sem culto publicado nos próximos 30 dias para testar'; end if;
  if c_mesmo_dia.id is null then c_mesmo_dia := c_longe; end if;   -- mesmo culto, outra vaga

  insert into public.pessoas (igreja_id, nome, sexo) values (v_igreja, 'Qwzteste Lider', 'F') returning id into p_lid;
  insert into public.pessoas (igreja_id, nome, sexo, data_nascimento, telefone)
    values (v_igreja, 'Qwzteste Vol Um', 'F', private.hoje() - interval '30 years', '5521900000001') returning id into p_v1;
  insert into public.pessoas (igreja_id, nome, sexo, data_nascimento)
    values (v_igreja, 'Qwzteste Vol Dois', 'F', private.hoje() - interval '30 years') returning id into p_v2;
  insert into auth.users (id, email, raw_app_meta_data) values
    (u_lid, 'pz.lid@exemplo.invalid', jsonb_build_object('pessoa_id', p_lid)),
    (u_v1,  'pz.v1@exemplo.invalid',  jsonb_build_object('pessoa_id', p_v1)),
    (u_v2,  'pz.v2@exemplo.invalid',  jsonb_build_object('pessoa_id', p_v2));
  update public.perfis set troca_senha_obrigatoria = false where id in (u_lid, u_v1, u_v2);
  insert into public.papeis_usuario (perfil_id, departamento_id, papel) values
    (u_lid, v_kids, 'lider'), (u_v1, v_kids, 'voluntaria'), (u_v2, v_kids, 'voluntaria');
  insert into public.voluntarias (departamento_id, pessoa_id, funcao, status) values (v_kids, p_v1, 'auxiliar', 'ativa') returning id into v1;
  insert into public.voluntarias (departamento_id, pessoa_id, funcao, status) values (v_kids, p_v2, 'auxiliar', 'ativa') returning id into v2;

  if c_perto.id is not null then
    insert into public.escala_itens (escala_id, culto_id, sala_id, funcao, voluntaria_id)
      values (c_perto.esc, c_perto.id, v_sala, 'auxiliar', v1) returning id into i_perto;
  end if;
  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao, voluntaria_id)
    values (c_longe.esc, c_longe.id, v_sala, 'auxiliar', v1) returning id into i_longe;
  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao)
    values (c_mesmo_dia.esc, c_mesmo_dia.id, v_sala, 'auxiliar') returning id into i_aberta1;
  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao)
    values (c_longe.esc, c_longe.id, v_sala, 'auxiliar') returning id into i_aberta2;

  perform set_config('role', 'authenticated', true);

  -- ---------- Voluntária 1 ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_v1, 'role', 'authenticated')::text, true);
  j := public.minha_escala();
  ok := (select (m->>'pode_desistir')::boolean and (m->>'prazo')::date = c_longe.data - 5
           from jsonb_array_elements(j->'minhas') m where (m->>'id')::uuid = i_longe);
  r := r || format(E'\n%s minha_escala mostra prazo (5 dias antes) e pode desistir', case when ok then '✅' else '❌' end); falhas := falhas + (not coalesce(ok,false))::int;
  ok := (select bool_and((a->>'dia_ocupado')::boolean) from jsonb_array_elements(j->'abertas') a
          where (a->>'id')::uuid in (i_aberta1, i_aberta2));
  r := r || format(E'\n%s vagas abertas do mesmo dia aparecem travadas', case when ok then '✅' else '❌' end); falhas := falhas + (not coalesce(ok,false))::int;

  begin perform public.pegar_vaga(i_aberta1);
    r := r || E'\n❌ pegou 2ª vaga no mesmo dia'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ não pega 2ª vaga no mesmo dia: ' || sqlerrm; end;

  begin perform public.responder_escala(i_longe, 'recusado', '  ');
    r := r || E'\n❌ desistiu sem motivo'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ desistir exige motivo'; end;

  if i_perto is not null then
    begin perform public.responder_escala(i_perto, 'recusado', 'Viagem de trabalho');
      r := r || E'\n❌ desistiu faltando menos de 5 dias'; falhas := falhas + 1;
    exception when others then r := r || E'\n✅ não desiste faltando menos de 5 dias: ' || sqlerrm; end;
    perform public.responder_escala(i_perto, 'ciente');
    ok := (select resposta = 'ciente' from public.escala_itens where id = i_perto);
    r := r || format(E'\n%s Ciente continua valendo depois do prazo', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;
  else
    r := r || E'\n(sem culto nos próximos 4 dias: teste do prazo vencido pulado)';
  end if;

  perform public.responder_escala(i_longe, 'recusado', 'Viagem de trabalho');
  perform set_config('role', 'postgres', true);
  ok := (select voluntaria_id is null and resposta = 'pendente' from public.escala_itens where id = i_longe)
        and exists (select 1 from public.escala_recusas where item_id = i_longe and motivo = 'Viagem de trabalho');
  r := r || format(E'\n%s desistência dentro do prazo libera a vaga e guarda o motivo', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;
  perform set_config('role', 'authenticated', true);

  begin j := public.confirmacoes_pendentes(14);
    r := r || E'\n❌ voluntária viu as confirmações pendentes'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ voluntária não vê as confirmações pendentes'; end;
  begin j := public.historico_desistencias(90);
    r := r || E'\n❌ voluntária viu o histórico de desistências'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ voluntária não vê o histórico de desistências'; end;

  -- agora sem vaga no dia, pode pegar UMA; a segunda do mesmo dia é recusada
  perform public.pegar_vaga(i_aberta1);
  begin perform public.pegar_vaga(i_aberta2);
    r := r || E'\n❌ pegou duas vagas abertas no mesmo dia'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ pega uma vaga aberta e a 2ª do mesmo dia é recusada'; end;

  -- ---------- Voluntária 2: fica pendente no culto longe ----------
  perform set_config('role', 'postgres', true);
  update public.escala_itens set voluntaria_id = v2, resposta = 'pendente' where id = i_aberta2;
  perform set_config('role', 'authenticated', true);

  -- ---------- Liderança ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_lid, 'role', 'authenticated')::text, true);
  j := public.confirmacoes_pendentes(30);
  ok := exists (select 1 from jsonb_array_elements(j->'itens') x where (x->>'id')::uuid = i_aberta2
                  and not (x->>'prazo_vencido')::boolean and x->>'nome' = 'Qwzteste Vol Dois');
  r := r || format(E'\n%s liderança vê quem não deu Ciente', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;
  ok := not exists (select 1 from jsonb_array_elements(j->'itens') x where (x->>'id')::uuid in (i_aberta1, coalesce(i_perto, i_aberta1)));
  r := r || format(E'\n%s quem já deu Ciente não aparece', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;
  j := public.historico_desistencias(90);
  ok := exists (select 1 from jsonb_array_elements(j) x where x->>'nome' = 'Qwzteste Vol Um' and x->>'motivo' = 'Viagem de trabalho');
  r := r || format(E'\n%s histórico mostra a desistência com o motivo', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;
  ok := exists (select 1 from public.notificacoes n where n.destinatario_id = u_lid and n.corpo like '%Motivo: Viagem de trabalho%');
  r := r || format(E'\n%s liderança recebeu a notificação com o motivo', case when ok then '✅' else '❌' end); falhas := falhas + (not ok)::int;

  raise exception 'RESULTADO DOS TESTES (falhas: %)%', falhas, r;
end $teste$;
