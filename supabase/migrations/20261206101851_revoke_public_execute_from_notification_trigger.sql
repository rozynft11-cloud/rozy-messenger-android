-- Trigger-only function: callers must not be able to invoke it directly.
-- PostgreSQL still invokes the function through its attached trigger.
REVOKE EXECUTE ON FUNCTION private.enqueue_message_notifications() FROM PUBLIC;
