begin;

-- Reouverture d'une section VALIDEE pour correction.
-- Historique immuable : la reouverture est tracee par un evenement
-- 'returned_for_changes' dont details.reopened_from vaut 'validated'.
create or replace function public.fiscal_reopen_section_input(
  p_actor_id uuid,
  p_dossier_id uuid,
  p_input_id uuid,
  p_note text
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_input public.fiscal_dossier_inputs%rowtype;
  v_dossier_status text;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  perform public.fiscal_assert_admin(p_actor_id);

  if p_actor_id is null or p_dossier_id is null or p_input_id is null then
    raise exception 'Demande de reouverture invalide.'
      using errcode = '22023';
  end if;

  if v_note is null then
    raise exception 'Un motif est obligatoire pour rouvrir une section.'
      using errcode = '22023';
  end if;

  if length(v_note) > 2000 then
    raise exception 'Le motif est limite a 2 000 caracteres.'
      using errcode = '22023';
  end if;

  select status
    into v_dossier_status
    from public.fiscal_dossiers
   where id = p_dossier_id
   for update;

  if not found then
    raise exception 'Dossier introuvable.'
      using errcode = 'P0002';
  end if;

  if v_dossier_status in ('validated', 'closed') then
    raise exception 'Le dossier est verrouille.'
      using errcode = '55000';
  end if;

  select *
    into v_input
    from public.fiscal_dossier_inputs
   where id = p_input_id
     and dossier_id = p_dossier_id
   for update;

  if not found then
    raise exception 'Section introuvable dans ce dossier.'
      using errcode = 'P0002';
  end if;

  if v_input.status <> 'validated' then
    raise exception 'Seule une section validee peut etre rouverte.'
      using errcode = '55000';
  end if;

  update public.fiscal_dossier_inputs
     set status = 'needs_changes',
         validated_by = null,
         validated_at = null,
         validation_note = v_note,
         updated_by = p_actor_id,
         updated_at = now()
   where id = p_input_id
     and dossier_id = p_dossier_id;

  insert into public.fiscal_dossier_input_events (
    input_id, actor_id, event_type, details
  )
  values (
    p_input_id,
    p_actor_id,
    'returned_for_changes',
    jsonb_build_object(
      'status', 'needs_changes',
      'section_code', v_input.section_code,
      'note', v_note,
      'version', v_input.version,
      'reopened_from', 'validated'
    )
  );

  return jsonb_build_object(
    'id', p_input_id,
    'dossier_id', p_dossier_id,
    'section_code', v_input.section_code,
    'status', 'needs_changes',
    'event_type', 'returned_for_changes',
    'reopened_from', 'validated'
  );
end;
$$;

revoke all on function public.fiscal_reopen_section_input(uuid, uuid, uuid, text)
  from public, anon, authenticated, service_role;

grant execute on function public.fiscal_reopen_section_input(uuid, uuid, uuid, text)
  to service_role;

comment on function public.fiscal_reopen_section_input(uuid, uuid, uuid, text) is
  'Rouvre pour correction une section validee d''un dossier non verrouille. Motif obligatoire, evenement trace.';

commit;