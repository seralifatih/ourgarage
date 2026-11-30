import 'package:supabase_flutter/supabase_flutter.dart';

/// Writes garage data to the household's cloud copy.
///
/// Deals in plain maps rather than Drift row types so the remote layer knows
/// nothing about the local schema, and so the mapping between the two lives in
/// exactly one place — [HouseholdMigrationService].
///
/// Every write is an upsert keyed on the row's uuid. The app generates v4 uuids
/// locally and reuses them verbatim as the remote primary keys, so there is no
/// id remapping anywhere in the system and a re-run of any upload converges on
/// the same rows instead of duplicating them.
abstract interface class RemoteGarage {
  Future<void> upsertVehicles(List<Map<String, dynamic>> rows);

  Future<void> upsertServiceRecords(List<Map<String, dynamic>> rows);

  Future<void> upsertReminderRules(List<Map<String, dynamic>> rows);

  /// Every row in the household.
  ///
  /// Returns rows in remote column shape, including tombstoned ones: a delete
  /// travels as an ordinary row carrying `deleted_at`, and filtering those out
  /// would mean deletions never reached a peer.
  Future<List<Map<String, dynamic>>> fetchHousehold(String householdId);

  /// Removes the vehicles with [vehicleIds] and their children.
  ///
  /// The compensating action for a failed upload, so it deletes only what
  /// that upload sent. Never the whole household: someone joining an existing
  /// household shares it with members whose garage must survive the joiner's
  /// failed upload. Children go first: service_records and reminder_rules
  /// reference vehicles with `on delete restrict`, so deleting vehicles first
  /// would be rejected by the database and leave the rollback half-done.
  Future<void> deleteVehicles(List<String> vehicleIds);

  /// Whether [householdId] has premium right now: `households.is_premium`,
  /// honouring `premium_expires_at`. Written only server-side (the RevenueCat
  /// webhook and `claim-premium`); readable by every member.
  Future<bool> fetchHouseholdPremium(String householdId);
}

/// [RemoteGarage] backed by Supabase.
class SupabaseRemoteGarage implements RemoteGarage {
  const SupabaseRemoteGarage();

  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<bool> fetchHouseholdPremium(String householdId) async {
    final row = await _client
        .from('households')
        .select('is_premium, premium_expires_at')
        .eq('id', householdId)
        .maybeSingle();
    return householdPremiumFromRow(row, DateTime.now());
  }

  @override
  Future<void> upsertVehicles(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    await _client.from('vehicles').upsert(rows, onConflict: 'id');
  }

  @override
  Future<void> upsertServiceRecords(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    await _client.from('service_records').upsert(rows, onConflict: 'id');
  }

  @override
  Future<void> upsertReminderRules(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    await _client.from('reminder_rules').upsert(rows, onConflict: 'id');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchHousehold(String householdId) async {
    // Vehicles carry household_id directly; their children are reached through
    // it, the same shape the RLS policies use. RLS would filter foreign rows
    // anyway — this is about fetching less, not about being safe.
    final vehicles = await _fetchPages(
      (from, to) => _client
          .from('vehicles')
          .select()
          .eq('household_id', householdId)
          .order('id')
          .range(from, to),
    );
    final out = [
      for (final row in vehicles) {...row, '_entity': 'vehicle'},
    ];
    if (vehicles.isEmpty) return out;

    final ids = [for (final row in vehicles) row['id'] as String];
    for (final (table, entity) in const [
      ('service_records', 'serviceRecord'),
      ('reminder_rules', 'reminderRule'),
    ]) {
      final rows = await _fetchPages(
        (from, to) => _client
            .from(table)
            .select()
            .inFilter('vehicle_id', ids)
            .order('id')
            .range(from, to),
      );
      out.addAll([
        for (final row in rows) {...row, '_entity': entity},
      ]);
    }

    return out;
  }

  /// PostgREST caps a response at 1,000 rows and says nothing about the rest.
  static const _pageSize = 1000;

  Future<List<Map<String, dynamic>>> _fetchPages(
    Future<List<Map<String, dynamic>>> Function(int from, int to) fetch,
  ) async {
    final out = <Map<String, dynamic>>[];
    while (true) {
      final page = await fetch(out.length, out.length + _pageSize - 1);
      out.addAll(page);
      if (page.length < _pageSize) return out;
    }
  }

  @override
  Future<void> deleteVehicles(List<String> vehicleIds) async {
    if (vehicleIds.isEmpty) return;

    // The children carry no household_id of their own, so they are reached
    // through their vehicle — the same shape as the RLS policies use.
    await _client
        .from('service_records')
        .delete()
        .inFilter('vehicle_id', vehicleIds);
    await _client
        .from('reminder_rules')
        .delete()
        .inFilter('vehicle_id', vehicleIds);
    await _client.from('vehicles').delete().inFilter('id', vehicleIds);
  }
}

/// Reads a `households` row's premium columns. An expiry in the past means
/// not premium even if the flag is still set — the webhook's EXPIRATION may
/// not have arrived yet, and showing premium past its end is the worse error.
bool householdPremiumFromRow(Map<String, dynamic>? row, DateTime now) {
  if (row == null || row['is_premium'] != true) return false;
  final expires = row['premium_expires_at'] as String?;
  if (expires == null) return true;
  return DateTime.parse(expires).isAfter(now);
}
