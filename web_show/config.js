// Live-kanaal om schermen te verbinden (Supabase Realtime). De sleutel is de
// openbare app-sleutel; er wordt niets opgeslagen.
const host = 'bzslnkuyspcxivmldkxq.supabase.co';
export const live = {
  url: `wss://${host}/realtime/v1/websocket`,
  key: 'sb_publishable_8KumaoytX310tgr-LnuWXQ_GQ2GKQ4l',
};
