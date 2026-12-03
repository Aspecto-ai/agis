-- AGIS: tilgang krever at økten er logget inn via Microsoft (Entra, der MFA håndheves).
-- Økter fra e-post/passord eller engangskode gir samme tilgang som anonyme (bare offentlige kart og publiserte dataområder).
-- amr-kravet i JWT-en er signert av Supabase og sier hvordan akkurat denne økten ble logget inn.
-- Kjørt i Supabase 2026-12-03 (migrasjonene agis_krev_microsoft_innlogging + agis_ms_session_grant_anon).

create or replace function public.kart_ms_session() returns boolean
language sql stable security definer set search_path = public, auth as $$
  select coalesce(
    exists (select 1 from jsonb_array_elements(coalesce(auth.jwt() -> 'amr', '[]'::jsonb)) a where a ->> 'method' = 'oauth')
    and exists (select 1 from auth.identities i where i.user_id = auth.uid() and i.provider = 'azure'),
  false);
$$;

create or replace function public.kart_uid() returns uuid
language sql stable set search_path = public as $$
  select case when public.kart_ms_session() then auth.uid() end;
$$;

create or replace function public.kart_my_email() returns text
language sql stable set search_path = public as $$
  select case when public.kart_ms_session() then lower(coalesce(auth.jwt() ->> 'email', '')) else '' end;
$$;

create or replace function public.kart_is_staff() returns boolean
language sql stable set search_path = public as $$
  select public.kart_my_email() like '%@aspecto.no';
$$;

create or replace function public.kart_can_view(p_map uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.kart_maps m
    where m.id = p_map
      and ( (m.is_public and not m.restricted)
        or (public.kart_is_staff() and not m.restricted)
        or m.owner_id = public.kart_uid()
        or (public.kart_my_email() <> '' and lower(coalesce(m.owner_email,'')) = public.kart_my_email())
        or exists (select 1 from public.kart_access a where a.map_id = m.id and a.email = public.kart_my_email())));
$$;

create or replace function public.kart_can_edit(p_map uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.kart_maps m
    where m.id = p_map
      and ( (public.kart_is_staff() and not m.restricted)
        or m.owner_id = public.kart_uid()
        or (public.kart_my_email() <> '' and lower(coalesce(m.owner_email,'')) = public.kart_my_email())
        or exists (select 1 from public.kart_access a where a.map_id = m.id and a.email = public.kart_my_email() and a.role = 'editor')));
$$;

drop policy if exists kart_maps_delete on public.kart_maps;
create policy kart_maps_delete on public.kart_maps for delete
  using (public.kart_is_staff() or owner_id = public.kart_uid());

drop policy if exists kart_comments_insert on public.kart_comments;
create policy kart_comments_insert on public.kart_comments for insert
  with check (public.kart_uid() is not null and public.kart_can_view(map_id));
drop policy if exists kart_comments_update on public.kart_comments;
create policy kart_comments_update on public.kart_comments for update
  using (author_id = public.kart_uid() or public.kart_can_edit(map_id));
drop policy if exists kart_comments_delete on public.kart_comments;
create policy kart_comments_delete on public.kart_comments for delete
  using (author_id = public.kart_uid() or public.kart_can_edit(map_id));

-- Anonyme evaluerer også policyene (via kart_is_staff); funksjonen returnerer bare false for dem.
grant execute on function public.kart_ms_session() to anon, authenticated;
grant execute on function public.kart_uid() to anon, authenticated;
