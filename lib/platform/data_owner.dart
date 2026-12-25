/// Bewaakt dat er altijd maar één isolate bij de lokale gegevens (Hive) en
/// de Supabase-sessie kan: de app zelf óf de achtergrondtaak.
/// Op het web bestaat er geen achtergrondtaak en doet dit niets.
library;

export 'data_owner_stub.dart' if (dart.library.isolate) 'data_owner_io.dart';
