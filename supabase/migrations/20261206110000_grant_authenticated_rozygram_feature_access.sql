-- Give authenticated clients the table privileges required by the
-- existing row-level security policies and the Rozygram API routes.
-- No privileges are granted to anon; RLS remains enabled on all four tables.

GRANT SELECT ON TABLE public.conversation_settings TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE
  ON TABLE public.message_reactions TO authenticated;

GRANT SELECT, INSERT, DELETE
  ON TABLE public.message_attachments TO authenticated;

GRANT SELECT, INSERT, DELETE
  ON TABLE public.pinned_messages TO authenticated;
