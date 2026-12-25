/// Supabase-project van EventFriend.
/// De publishable key is bedoeld om in apps te staan; de gegevens zijn
/// afgeschermd met Row Level Security (alleen jouw account kan erbij).
library;

/// Met --dart-define=SUPABASE_URL=… te wijzigen (alleen om te testen).
const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
    defaultValue: 'https://bzslnkuyspcxivmldkxq.supabase.co');
const supabaseKey = 'sb_publishable_8KumaoytX310tgr-LnuWXQ_GQ2GKQ4l';
