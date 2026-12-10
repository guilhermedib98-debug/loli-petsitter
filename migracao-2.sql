-- =====================================================================
-- LOLI PET SITTER · atualização 2
-- Planos de passeio, nº de animais na visita e a tabela de preços nova.
-- Rode no SQL Editor do Supabase. Pode rodar mais de uma vez sem problema.
-- =====================================================================

-- quantos animais tem na casa, usado na visita
alter table reservas add column if not exists pets_na_casa int;

-- qual plano de passeio, quando o serviço for plano mensal
alter table reservas add column if not exists plano text;

-- os quatro planos de dog walker, editáveis em Mais > Preços e dados
alter table config add column if not exists plano_basico   numeric default 220;
alter table config add column if not exists plano_inter    numeric default 330;
alter table config add column if not exists plano_premium  numeric default 380;
alter table config add column if not exists plano_premium2 numeric default 550;

-- tabela de preços da Lorayne, dezembro de 2026
update config set
  preco_diaria      = 100,   -- hospedagem, por diária
  preco_meia_diaria = 60,    -- creche, por dia
  preco_visita      = 80,    -- visita na casa do tutor
  plano_basico      = 220,   -- 2x por semana, 30 min
  plano_inter       = 330,   -- 3x por semana, 30 min
  plano_premium     = 380,   -- 2x por semana, 1 hora
  plano_premium2    = 550    -- 3x por semana, 1 hora
where id = 1;

-- ---------------------------------------------------------------------
-- Conserta os serviços já cadastrados cuja quantidade ficou em 1
-- quando o período tem vários dias. Hospedagem conta noites, o resto
-- conta dias. O total é refeito com o mesmo valor por unidade.
-- ---------------------------------------------------------------------
update reservas r set
  qtd = d.certo,
  total = greatest(0, d.certo * coalesce(r.valor_unit,0) + coalesce(r.adicionais,0) - coalesce(r.desconto,0))
from (
  select id,
         case when tipo = 'hospedagem'
              then greatest(1, (fim - inicio))
              else (fim - inicio) + 1
         end as certo
  from reservas
  where inicio is not null and fim is not null and status <> 'cancelada'
) d
where r.id = d.id and r.qtd <> d.certo;

-- o portal do tutor passa a enxergar os dois campos novos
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
          'orientacoes',r.orientacoes,'pets_na_casa',r.pets_na_casa,'plano',r.plano,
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

revoke all on function portal_dados(text, text) from public, anon;
grant execute on function portal_dados(text, text) to anon, authenticated;
