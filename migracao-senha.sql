-- =====================================================================
-- LOLI PET SITTER · atualização: senha do tutor no painel
-- Rode no SQL Editor do Supabase. Pode rodar mais de uma vez sem problema.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

alter table tutores add column if not exists senha_hash    text;
alter table tutores add column if not exists senha_em      timestamptz;
alter table tutores add column if not exists tentativas    int default 0;
alter table tutores add column if not exists bloqueado_ate timestamptz;

-- ---------- quem é esse link, antes de pedir qualquer coisa ----------
create or replace function portal_status(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_pet pets; v_tut tutores;
begin
  select * into v_pet from pets where token = p_token and ativo;
  if not found then return null; end if;
  select * into v_tut from tutores where id = v_pet.tutor_id;
  return jsonb_build_object(
    'pet', v_pet.nome,
    'tutor', coalesce(v_tut.nome,''),
    'fim_telefone', right(regexp_replace(coalesce(v_tut.telefone,''), '\D', '', 'g'), 4),
    'tem_senha', v_tut.senha_hash is not null,
    'bloqueado', coalesce(v_tut.bloqueado_ate > now(), false),
    'negocio', (select negocio from config where id = 1),
    'responsavel', (select responsavel from config where id = 1)
  );
end $$;

-- ---------- primeira vez: o tutor cria a senha dele ----------
create or replace function portal_criar_senha(p_token text, p_senha text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_tut uuid; v_ja boolean;
begin
  if length(coalesce(p_senha,'')) < 4 then
    return jsonb_build_object('ok', false, 'erro', 'A senha precisa de pelo menos 4 caracteres.');
  end if;
  select t.id, t.senha_hash is not null into v_tut, v_ja
    from pets p join tutores t on t.id = p.tutor_id
    where p.token = p_token and p.ativo;
  if v_tut is null then return jsonb_build_object('ok', false, 'erro', 'Link inválido.'); end if;
  if v_ja then return jsonb_build_object('ok', false, 'erro', 'Esse acesso já tem senha.'); end if;
  update tutores set senha_hash = extensions.crypt(p_senha, extensions.gen_salt('bf')),
    senha_em = now(), tentativas = 0, bloqueado_ate = null where id = v_tut;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- confere a senha e devolve um passe curto ----------
create or replace function portal_entrar(p_token text, p_senha text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_tut tutores; v_id uuid;
begin
  select t.* into v_tut from pets p join tutores t on t.id = p.tutor_id
    where p.token = p_token and p.ativo;
  if v_tut.id is null then return jsonb_build_object('ok', false, 'erro', 'Link inválido.'); end if;
  if coalesce(v_tut.bloqueado_ate > now(), false) then
    return jsonb_build_object('ok', false, 'erro', 'Muitas tentativas. Tente de novo daqui a pouco.');
  end if;
  if v_tut.senha_hash is null then return jsonb_build_object('ok', false, 'erro', 'Ainda não tem senha.'); end if;
  if v_tut.senha_hash = extensions.crypt(p_senha, v_tut.senha_hash) then
    update tutores set tentativas = 0, bloqueado_ate = null where id = v_tut.id;
    return jsonb_build_object('ok', true);
  end if;
  update tutores set tentativas = coalesce(tentativas,0) + 1,
    bloqueado_ate = case when coalesce(tentativas,0) + 1 >= 6 then now() + interval '15 minutes' else null end
    where id = v_tut.id;
  return jsonb_build_object('ok', false, 'erro', 'Senha incorreta.');
end $$;

-- ---------- as funções do painel agora pedem a senha ----------
create or replace function portal_dados(p_token text, p_senha text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_pet pets; v_tut tutores; v_out jsonb;
begin
  select * into v_pet from pets where token = p_token and ativo;
  if not found then return null; end if;
  select * into v_tut from tutores where id = v_pet.tutor_id;

  if v_tut.senha_hash is not null then
    if p_senha is null or v_tut.senha_hash <> extensions.crypt(p_senha, v_tut.senha_hash) then
      return jsonb_build_object('precisa_senha', true);
    end if;
  end if;

  select jsonb_build_object(
    'pet', to_jsonb(v_pet) - 'token',
    'tutor', jsonb_build_object('nome', v_tut.nome, 'telefone', v_tut.telefone),
    'config', (select jsonb_build_object('negocio',c.negocio,'responsavel',c.responsavel,'whatsapp',c.whatsapp,
                 'instagram',c.instagram,'pix_chave',c.pix_chave,'pix_nome',c.pix_nome,'pix_cidade',c.pix_cidade,
                 'orientacoes',c.orientacoes,'termo',c.termo,'preco_banho_tosa',c.preco_banho_tosa) from config c where c.id=1),
    'reservas', coalesce((
      select jsonb_agg(x order by x->>'inicio' desc) from (
        select jsonb_build_object(
          'id',r.id,'tipo',r.tipo,'inicio',r.inicio,'fim',r.fim,'entrega_hora',r.entrega_hora,
          'retirada_hora',r.retirada_hora,'qtd',r.qtd,'valor_unit',r.valor_unit,'adicionais',r.adicionais,
          'desconto',r.desconto,'total',r.total,'banho_tosa',r.banho_tosa,'status',r.status,
          'orientacoes',r.orientacoes,
          'pago',coalesce((select sum(p.valor) from pagamentos p where p.reserva_id=r.id),0),
          'ocorrencias',coalesce((select jsonb_agg(jsonb_build_object('data',o.data,'hora',o.hora,'realizado',o.realizado,'obs',o.obs,'foto_url',o.foto_url) order by o.data)
                                  from ocorrencias o where o.reserva_id=r.id),'[]'::jsonb),
          'diario',coalesce((select jsonb_agg(jsonb_build_object('momento',d.momento,'tipo',d.tipo,'texto',d.texto,'foto_url',d.foto_url,'humor',d.humor) order by d.momento desc)
                             from diario d where d.reserva_id=r.id),'[]'::jsonb)
        ) as x from reservas r where r.pet_id = v_pet.id and r.status <> 'cancelada'
      ) s), '[]'::jsonb),
    'produtos', coalesce((select jsonb_agg(jsonb_build_object('id',pr.id,'nome',pr.nome,'descricao',pr.descricao,'preco',pr.preco,'foto_url',pr.foto_url) order by pr.ordem)
                          from produtos pr where pr.ativo),'[]'::jsonb),
    'dias_total', coalesce((select sum(r.qtd) from reservas r where r.pet_id=v_pet.id and r.tipo in ('hospedagem','creche') and r.status='concluida'),0)
  ) into v_out;
  return v_out;
end $$;

create or replace function portal_anamnese(p_token text, p_anamnese jsonb, p_termo boolean, p_senha text default null)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid; v_hash text;
begin
  select p.id, t.senha_hash into v_id, v_hash
    from pets p join tutores t on t.id = p.tutor_id where p.token = p_token and p.ativo;
  if v_id is null then return false; end if;
  if v_hash is not null and (p_senha is null or v_hash <> extensions.crypt(p_senha, v_hash)) then return false; end if;

  update pets set
    anamnese = p_anamnese,
    anamnese_em = now(),
    termo_aceito = coalesce(p_termo,false),
    raca  = coalesce(nullif(p_anamnese->>'raca',''),  raca),
    porte = coalesce(nullif(p_anamnese->>'porte',''), porte),
    sexo  = coalesce(nullif(p_anamnese->>'sexo',''),  sexo)
  where id = v_id;

  update reservas set status = 'confirmada' where pet_id = v_id and status = 'pendente';
  return true;
end $$;

create or replace function portal_solicitar(p_token text, p_tipo text, p_detalhe text, p_senha text default null)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid; v_res uuid; v_hash text;
begin
  select p.id, t.senha_hash into v_id, v_hash
    from pets p join tutores t on t.id = p.tutor_id where p.token = p_token and p.ativo;
  if v_id is null then return false; end if;
  if v_hash is not null and (p_senha is null or v_hash <> extensions.crypt(p_senha, v_hash)) then return false; end if;
  select id into v_res from reservas where pet_id = v_id and status in ('confirmada','em_andamento','pendente')
    order by inicio desc limit 1;
  insert into solicitacoes (pet_id, reserva_id, tipo, detalhe) values (v_id, v_res, p_tipo, left(coalesce(p_detalhe,''), 1000));
  return true;
end $$;

-- ---------- permissões ----------
revoke all on function portal_status(text)                              from public, anon;
revoke all on function portal_criar_senha(text, text)                   from public, anon;
revoke all on function portal_entrar(text, text)                        from public, anon;
revoke all on function portal_dados(text, text)                         from public, anon;
revoke all on function portal_anamnese(text, jsonb, boolean, text)      from public, anon;
revoke all on function portal_solicitar(text, text, text, text)         from public, anon;

grant execute on function portal_status(text)                           to anon, authenticated;
grant execute on function portal_criar_senha(text, text)                to anon, authenticated;
grant execute on function portal_entrar(text, text)                     to anon, authenticated;
grant execute on function portal_dados(text, text)                      to anon, authenticated;
grant execute on function portal_anamnese(text, jsonb, boolean, text)   to anon, authenticated;
grant execute on function portal_solicitar(text, text, text, text)      to anon, authenticated;

-- as versões antigas sem senha saem de circulação
drop function if exists portal_dados(text);
drop function if exists portal_anamnese(text, jsonb, boolean);
drop function if exists portal_solicitar(text, text, text);
