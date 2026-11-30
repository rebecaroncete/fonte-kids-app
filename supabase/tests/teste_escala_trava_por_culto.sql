-- =====================================================================
-- Teste: trava do "Quero esta vaga" por CULTO (30/11/2026).
-- Pode manhã + noite no mesmo dia; não pode duas vagas no mesmo culto.
-- DADOS 100% FICTÍCIOS, dentro de um bloco DESFEITO no final: o resultado
-- aparece na mensagem "RESULTADO DOS TESTES" (deve dar falhas: 0).
-- =====================================================================
do $teste$
declare
  u_v1 uuid := gen_random_uuid(); p_v1 uuid; v1 uuid;
  v_kids uuid; v_igreja uuid; v_sala uuid;
  c_a record; c_b record;
  i_meu uuid; i_mesmo_culto uuid; i_outro_culto uuid;
  j jsonb; ok boolean; r text := ''; falhas int := 0;
begin
  select id, igreja_id into v_kids, v_igreja from public.departamentos where slug = 'kids';
  select id into v_sala from public.salas where departamento_id = v_kids order by idade_min desc limit 1;
  -- dois cultos publicados no mesmo dia (manhã e noite)
  select c.id, c.data, e.id as esc into c_a from public.cultos c
    join public.escalas e on e.departamento_id = v_kids and e.mes_referencia = date_trunc('month', c.data)::date and e.status = 'publicada'
   where not c.cancelado and c.data >= private.hoje()
     and exists (select 1 from public.cultos c2 where c2.data = c.data and c2.id <> c.id and not c2.cancelado and c2.horario > c.horario)
   order by c.data, c.horario limit 1;
  if c_a.id is null then raise exception 'Sem dia com dois cultos publicados para testar'; end if;
  select c.id, c.data, c_a.esc as esc into c_b from public.cultos c
   where c.data = c_a.data and c.id <> c_a.id and not c.cancelado order by c.horario desc limit 1;

  insert into public.pessoas (igreja_id, nome, sexo, data_nascimento)
    values (v_igreja, 'Qwzteste Vol Culto', 'F', private.hoje() - interval '30 years') returning id into p_v1;
  insert into auth.users (id, email, raw_app_meta_data) values (u_v1, 'tc.v1@exemplo.invalid', jsonb_build_object('pessoa_id', p_v1));
  update public.perfis set troca_senha_obrigatoria = false where id = u_v1;
  insert into public.papeis_usuario (perfil_id, departamento_id, papel) values (u_v1, v_kids, 'voluntaria');
  insert into public.voluntarias (departamento_id, pessoa_id, funcao, status) values (v_kids, p_v1, 'auxiliar', 'ativa') returning id into v1;

  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao, voluntaria_id, resposta)
    values (c_a.esc, c_a.id, v_sala, 'auxiliar', v1, 'ciente') returning id into i_meu;
  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao)
    values (c_a.esc, c_a.id, v_sala, 'auxiliar') returning id into i_mesmo_culto;
  insert into public.escala_itens (escala_id, culto_id, sala_id, funcao)
    values (c_b.esc, c_b.id, v_sala, 'auxiliar') returning id into i_outro_culto;

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', u_v1, 'role', 'authenticated')::text, true);

  j := public.minha_escala();
  ok := (select (a->>'culto_ocupado')::boolean from jsonb_array_elements(j->'abertas') a where (a->>'id')::uuid = i_mesmo_culto);
  r := r || format(E'\n%s vaga do mesmo culto aparece travada', case when ok then '✅' else '❌' end); falhas := falhas + (not coalesce(ok,false))::int;
  ok := (select not (a->>'culto_ocupado')::boolean from jsonb_array_elements(j->'abertas') a where (a->>'id')::uuid = i_outro_culto);
  r := r || format(E'\n%s vaga do outro culto do mesmo dia aparece liberada', case when ok then '✅' else '❌' end); falhas := falhas + (not coalesce(ok,false))::int;

  begin perform public.pegar_vaga(i_mesmo_culto);
    r := r || E'\n❌ pegou 2ª vaga no mesmo culto'; falhas := falhas + 1;
  exception when others then r := r || E'\n✅ não pega 2ª vaga no mesmo culto: ' || sqlerrm; end;

  begin perform public.pegar_vaga(i_outro_culto);
    r := r || E'\n✅ pega vaga no outro culto do mesmo dia (manhã + noite)';
  exception when others then r := r || E'\n❌ não deixou pegar o outro culto do dia: ' || sqlerrm; falhas := falhas + 1; end;

  raise exception 'RESULTADO DOS TESTES (falhas: %)%', falhas, r;
end $teste$;
