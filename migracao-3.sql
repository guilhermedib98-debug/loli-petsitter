-- =====================================================================
-- LOLI PET SITTER · atualização 3
-- Dias da semana do plano de passeios, pra cair tudo no calendário.
-- Rode no SQL Editor do Supabase. Pode rodar mais de uma vez.
-- =====================================================================

-- dias da semana do plano, guardados como "1,3,5" (0 = domingo)
alter table reservas add column if not exists dias_semana text;
