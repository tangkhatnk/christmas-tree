-- Removes everything setup.sql created, letters included. There is no undo: export the letters first.
drop function public.noel_tree(bigint, text), public.noel_hang(uuid, jsonb, text, uuid, text), public.noel_read(uuid, text),
  public.noel_move(uuid, jsonb, text), public.noel_drop(uuid, text);
drop schema noel cascade;
