-- =====================================================================
-- LOLI PET SITTER - schema completo
-- Rode isso no SQL Editor do Supabase (uma vez só)
-- =====================================================================

-- ---------- TABELAS ----------
create table if not exists config (
  id            int primary key default 1,
  negocio       text default 'Loli Pet Sitter',
  responsavel   text default 'Lorayne A. Pelorca',
  whatsapp      text default '',
  instagram     text default 'loli.petsitter',
  pix_chave     text default '',
  pix_nome      text default '',
  pix_cidade    text default 'SAO PAULO',
  preco_diaria       numeric default 80,
  preco_meia_diaria  numeric default 50,
  preco_visita       numeric default 100,
  preco_passeio      numeric default 40,
  preco_banho_tosa   numeric default 70,
  taxa_feriado       numeric default 20,
  max_pets      int default 4,
  orientacoes   text default 'Mande a ração separada por refeição, o pote, a coleira e o cobertorzinho dele. Entrega e retirada combinadas no horário marcado.',
  termo         text default 'Autorizo a hospedagem do meu pet e declaro que as informações acima são verdadeiras. Em caso de emergência autorizo o atendimento veterinário conforme indicado. Estou ciente de que a hospedagem é em ambiente residencial com outros animais.',
  constraint config_single check (id = 1)
);
insert into config (id) values (1) on conflict do nothing;

create table if not exists tutores (
  id          uuid primary key default gen_random_uuid(),
  nome        text not null,
  telefone    text,
  email       text,
  endereco    text,
  obs         text,
  criado_em   timestamptz default now()
);

create table if not exists pets (
  id            uuid primary key default gen_random_uuid(),
  tutor_id      uuid references tutores(id) on delete cascade,
  nome          text not null,
  especie       text default 'Cão',
  raca          text,
  porte         text,
  sexo          text,
  foto_url      text,
  resumo        text,
  tags          text[] default '{}',
  nao_convive   text,
  anamnese      jsonb default '{}'::jsonb,
  anamnese_em   timestamptz,
  termo_aceito  boolean default false,
  token         text unique default replace(gen_random_uuid()::text,'-',''),
  ativo         boolean default true,
  criado_em     timestamptz default now()
);
create index if not exists pets_tutor_idx on pets(tutor_id);

create table if not exists reservas (
  id            uuid primary key default gen_random_uuid(),
  pet_id        uuid references pets(id) on delete cascade,
  tipo          text not null default 'hospedagem',   -- hospedagem | creche | passeio | visita
  inicio        date,
  fim           date,
  entrega_hora  text,
  retirada_hora text,
  qtd           numeric default 1,                    -- diárias ou nº de ocorrências
  valor_unit    numeric default 0,
  adicionais    numeric default 0,
  desconto      numeric default 0,
  total         numeric default 0,
  banho_tosa    boolean default false,
  status        text default 'pendente',              -- pendente | confirmada | em_andamento | concluida | cancelada
  orientacoes   text,
  obs           text,
  criado_em     timestamptz default now()
);
create index if not exists reservas_pet_idx on reservas(pet_id);
create index if not exists reservas_data_idx on reservas(inicio, fim);

create table if not exists ocorrencias (
  id            uuid primary key default gen_random_uuid(),
  reserva_id    uuid references reservas(id) on delete cascade,
  data          date not null,
  hora          text,
  realizado     boolean default false,
  realizado_em  timestamptz,
  valor         numeric default 0,
  checklist     jsonb default '{}'::jsonb,
  foto_url      text,
  obs           text
);
create index if not exists ocor_res_idx on ocorrencias(reserva_id);

create table if not exists pagamentos (
  id          uuid primary key default gen_random_uuid(),
  reserva_id  uuid references reservas(id) on delete cascade,
  valor       numeric not null,
  metodo      text default 'PIX',
  data        date default current_date,
  obs         text,
  criado_em   timestamptz default now()
);
create index if not exists pag_res_idx on pagamentos(reserva_id);

create table if not exists diario (
  id          uuid primary key default gen_random_uuid(),
  reserva_id  uuid references reservas(id) on delete cascade,
  pet_id      uuid references pets(id) on delete cascade,
  momento     timestamptz default now(),
  tipo        text default 'nota',   -- refeicao|xixi|coco|passeio|soneca|brincadeira|medicacao|foto|nota
  texto       text,
  foto_url    text,
  humor       text
);
create index if not exists diario_res_idx on diario(reserva_id, momento desc);

create table if not exists produtos (
  id        uuid primary key default gen_random_uuid(),
  nome      text not null,
  descricao text,
  preco     numeric default 0,
  foto_url  text,
  ativo     boolean default true,
  ordem     int default 0
);

create table if not exists solicitacoes (
  id          uuid primary key default gen_random_uuid(),
  pet_id      uuid references pets(id) on delete cascade,
  reserva_id  uuid references reservas(id) on delete set null,
  tipo        text,          -- banho_tosa | produto | mensagem
  detalhe     text,
  status      text default 'nova',   -- nova | feita | recusada
  criado_em   timestamptz default now()
);

-- ---------- RLS: só quem estiver logado mexe nos dados ----------
alter table config       enable row level security;
alter table tutores      enable row level security;
alter table pets         enable row level security;
alter table reservas     enable row level security;
alter table ocorrencias  enable row level security;
alter table pagamentos   enable row level security;
alter table diario       enable row level security;
alter table produtos     enable row level security;
alter table solicitacoes enable row level security;

do $$
declare t text;
begin
  foreach t in array array['config','tutores','pets','reservas','ocorrencias','pagamentos','diario','produtos','solicitacoes']
  loop
    execute format('drop policy if exists admin_all on %I', t);
    execute format('create policy admin_all on %I for all to authenticated using (true) with check (true)', t);
  end loop;
end $$;

-- ---------- PORTAL DO TUTOR (sem login, só com o token do link) ----------
create or replace function portal_dados(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_pet pets; v_out jsonb;
begin
  select * into v_pet from pets where token = p_token and ativo;
  if not found then return null; end if;

  select jsonb_build_object(
    'pet', to_jsonb(v_pet) - 'token',
    'tutor', (select jsonb_build_object('nome',t.nome,'telefone',t.telefone) from tutores t where t.id = v_pet.tutor_id),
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

create or replace function portal_anamnese(p_token text, p_anamnese jsonb, p_termo boolean)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from pets where token = p_token and ativo;
  if not found then return false; end if;
  update pets set anamnese = p_anamnese, anamnese_em = now(), termo_aceito = coalesce(p_termo,false) where id = v_id;
  update reservas set status = 'confirmada' where pet_id = v_id and status = 'pendente';
  return true;
end $$;

create or replace function portal_solicitar(p_token text, p_tipo text, p_detalhe text)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_res uuid;
begin
  select id into v_id from pets where token = p_token and ativo;
  if not found then return false; end if;
  select id into v_res from reservas where pet_id = v_id and status in ('confirmada','em_andamento','pendente') order by inicio desc limit 1;
  insert into solicitacoes (pet_id, reserva_id, tipo, detalhe) values (v_id, v_res, p_tipo, left(coalesce(p_detalhe,''), 1000));
  return true;
end $$;

revoke all on function portal_dados(text)                      from public, anon;
revoke all on function portal_anamnese(text, jsonb, boolean)   from public, anon;
revoke all on function portal_solicitar(text, text, text)      from public, anon;
grant execute on function portal_dados(text)                    to anon, authenticated;
grant execute on function portal_anamnese(text, jsonb, boolean) to anon, authenticated;
grant execute on function portal_solicitar(text, text, text)    to anon, authenticated;

-- ---------- STORAGE (fotos do diário e dos pets) ----------
insert into storage.buckets (id, name, public) values ('fotos','fotos',true) on conflict (id) do nothing;
drop policy if exists fotos_read  on storage.objects;
drop policy if exists fotos_write on storage.objects;
drop policy if exists fotos_del   on storage.objects;
create policy fotos_read  on storage.objects for select using (bucket_id = 'fotos');
create policy fotos_write on storage.objects for insert to authenticated with check (bucket_id = 'fotos');
create policy fotos_del   on storage.objects for delete to authenticated using (bucket_id = 'fotos');
