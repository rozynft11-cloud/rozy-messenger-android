-- Restrict conversation membership changes to the intended columns.
-- A member may update only their own read cursor; role and identity are immutable
-- through the table API. Membership changes remain routed through guarded RPCs.
REVOKE UPDATE ON TABLE public.conversation_members FROM authenticated;
GRANT UPDATE (last_read_at) ON TABLE public.conversation_members TO authenticated;

DROP POLICY IF EXISTS "Users can remove own membership" ON public.conversation_members;
DROP POLICY IF EXISTS "Users can remove own non-owner membership" ON public.conversation_members;
CREATE POLICY "Users can remove own non-owner membership"
ON public.conversation_members
FOR DELETE
TO authenticated
USING (user_id = (SELECT auth.uid()) AND role <> 'owner');
