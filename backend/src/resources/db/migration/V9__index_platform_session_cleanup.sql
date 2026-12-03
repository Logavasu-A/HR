create index if not exists platform_sessions_user_id_idx on platform_sessions (user_id);
create index if not exists platform_sessions_expires_at_idx on platform_sessions (expires_at);
