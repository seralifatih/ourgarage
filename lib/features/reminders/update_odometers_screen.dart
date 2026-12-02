import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_routes.dart';
import '../../core/widgets/readable_width.dart';
import '../../core/widgets/load_error_view.dart';
import '../../core/theme.dart';
import '../../data/local/database.dart';
import '../../data/repositories/providers.dart';
import '../../data/repositories/stream_providers.dart';
import '../vehicles/widgets/odometer_correction_dialog.dart';
import 'distance_alert_planner.dart';
import 'odometer_nudge_provider.dart';
import 'odometer_nudge_service.dart';
import 'reminder_notification_scheduler.dart';
import 'widgets/distance_alert_snack_bar.dart';
import 'widgets/due_now_alert_sheet.dart';

/// Where the odometer nudge lands: every vehicle, one field each, one Save.
///
/// Deliberately not a per-vehicle flow. The nudge is the only thing keeping
/// distance-based reminders alive, and making someone navigate into each
/// vehicle in turn is exactly the friction that would stop them bothering.
class UpdateOdometersScreen extends ConsumerWidget {
  const UpdateOdometersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehiclesAsync = ref.watch(vehiclesStreamProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Update odometers')),
      body: vehiclesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => LoadErrorView(
          message: "Couldn't load your vehicles",
          error: error,
          stackTrace: stack,
          onRetry: () => ref.invalidate(vehiclesStreamProvider),
        ),
        data: (vehicles) {
          if (vehicles.isEmpty) {
            return const Center(child: Text('No vehicles yet'));
          }
          return _UpdateOdometersForm(vehicles: vehicles);
        },
      ),
    );
  }
}

class _UpdateOdometersForm extends ConsumerStatefulWidget {
  const _UpdateOdometersForm({required this.vehicles});

  final List<Vehicle> vehicles;

  @override
  ConsumerState<_UpdateOdometersForm> createState() =>
      _UpdateOdometersFormState();
}

class _UpdateOdometersFormState extends ConsumerState<_UpdateOdometersForm> {
  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};

  /// The field for [vehicle], created on first use so a vehicle that arrives
  /// while the screen is open (a sync, or one added elsewhere) gets one too.
  TextEditingController _controllerFor(Vehicle vehicle) {
    return _controllers.putIfAbsent(
      vehicle.id,
      () => TextEditingController(text: vehicle.odometer.toString()),
    );
  }

  bool _saving = false;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Form(
      key: _formKey,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: ListView(
        padding: readablePadding(
          context,
          const EdgeInsets.fromLTRB(16, 16, 16, 32),
        ),
        children: [
          Text(
            'Enter what each one reads now. Anything you leave unchanged is '
            'left alone.',
            style: AppTextStyles.listSubtitle.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          for (final vehicle in widget.vehicles) ...[
            TextFormField(
              controller: _controllerFor(vehicle),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: vehicle.nickname,
                suffixText: vehicle.odometerUnit,
                border: const OutlineInputBorder(),
              ),
              validator: _validate,
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
      ),
    );
  }

  String? _validate(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return 'Enter a reading';
    if (int.tryParse(value) == null) return 'Enter a number';
    // A lower reading is not an error here, as in the single-vehicle sheet:
    // it is how a mistyped reading gets fixed. [_save] asks first.
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // Every provider is read before the first await.
    final vehicleRepository = ref.read(vehicleRepositoryProvider);
    final nudge = ref.read(odometerNudgeServiceProvider);
    final scheduler = ref.read(reminderNotificationSchedulerProvider);
    final messenger = ScaffoldMessenger.of(context);

    // Set before the first await, so a second tap can't start a second save.
    setState(() => _saving = true);

    void failed(String message, Object error, StackTrace stack) {
      debugPrint('Odometer update failed: $error\n$stack');
      if (!mounted) return;
      setState(() => _saving = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    // Only changed values are written, so an untouched vehicle keeps its
    // existing odometerUpdatedAt rather than looking freshly confirmed.
    final readings = <String, int>{};
    final corrections = <OdometerCorrection>[];
    try {
      for (final vehicle in widget.vehicles) {
        final entered = int.tryParse(_controllerFor(vehicle).text.trim());
        if (entered == null || entered == vehicle.odometer) continue;
        readings[vehicle.id] = entered;

        // Compared against the stored reading, not the one this screen
        // opened with: a sync or a service record may have moved it since.
        final current =
            (await vehicleRepository.getVehicle(vehicle.id))?.odometer ??
            vehicle.odometer;
        if (entered < current) {
          corrections.add(
            OdometerCorrection(
              value: entered,
              current: current,
              unit: vehicle.odometerUnit,
              nickname: vehicle.nickname,
            ),
          );
        }
      }
    } catch (error, stack) {
      failed("Couldn't save the readings. Please try again.", error, stack);
      return;
    }
    if (!mounted) return;

    // One question for every lowered reading; a no saves nothing, so the
    // user can fix the field and save again.
    if (corrections.isNotEmpty &&
        !await confirmOdometerCorrection(context, corrections)) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    if (!mounted) return;

    final List<DueAfterUpdate> due;
    try {
      due = await nudge.saveReadings(readings);
    } catch (error, stack) {
      // Readings are written one vehicle at a time, so some may have landed.
      failed(
        "Couldn't save every reading. Check them and try again.",
        error,
        stack,
      );
      return;
    }

    // Claimed before the re-plan below, which would otherwise raise the same
    // alerts as notifications on this phone. Other members get those.
    var alerts = const <DistanceAlert>[];
    try {
      alerts = await scheduler.claimDistanceAlerts(readings.keys.toSet());
    } catch (error, stack) {
      debugPrint('Distance alert check failed: $error\n$stack');
    }
    // The due-now sheet already names the rules it lists.
    final dueRuleIds = {for (final item in due) item.ruleId};
    final unlisted = [
      for (final alert in alerts)
        if (!dueRuleIds.contains(alert.ruleId)) alert,
    ];

    // On-screen statuses follow the vehicle stream by themselves; scheduled
    // notifications don't, so they are rebuilt from the new readings. The
    // readings are already saved, so a failure here is only logged: the next
    // app resume rebuilds the schedule anyway.
    try {
      await scheduler.rescheduleAll();
    } catch (error, stack) {
      debugPrint('Rescheduling after odometer update failed: $error\n$stack');
    }

    if (!mounted) return;

    if (due.isEmpty) {
      context.go(AppRoutes.vehicleList);
      showDistanceAlertSnackBar(messenger, unlisted);
      return;
    }

    final choice = await DueNowAlertSheet.show(context, due);
    if (!mounted) return;

    // "Log it now" jumps straight to the service form for that vehicle;
    // anything else just returns to the garage.
    if (choice != null && choice.$1 == DueNowAction.logIt) {
      context.go(AppRoutes.addService(choice.$2.vehicleId));
      return;
    }

    context.go(AppRoutes.vehicleList);
    showDistanceAlertSnackBar(messenger, unlisted);
  }
}
