import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import '../interaction/decomposition_tree_intent.dart';

/// R2 live renderer boundary. The widget owns no visual data or selection
/// authority; it accepts only leases resolved by the injected D08 registry.
final class RegisteredAuthorizedVisualView extends StatefulWidget {
  const RegisteredAuthorizedVisualView({
    super.key,
    required this.resultsPort,
    required this.visualPort,
    required this.context,
    required this.visual,
    required this.builder,
    this.onFilterIntent,
    this.isLoading = false,
    this.hasError = false,
  });

  final ErrorAwareQueryResultsPort resultsPort;
  final RegisteredVisualizationPort visualPort;
  final OperationContext context;
  final RegisteredVisualRef visual;
  final Widget Function(
    BuildContext context,
    RegisteredVisualLease lease,
    ValueChanged<VisualSelectionRef> onSelect,
  )
  builder;
  final ValueChanged<FilterIntent>? onFilterIntent;
  final bool isLoading;
  final bool hasError;

  @override
  State<RegisteredAuthorizedVisualView> createState() =>
      _RegisteredAuthorizedVisualViewState();
}

final class _RegisteredAuthorizedVisualViewState
    extends State<RegisteredAuthorizedVisualView> {
  StreamSubscription<QueryResultRevocation>? _revocations;
  Timer? _timer;
  Timer? _expiryTimer;
  RegisteredVisualLease? _lease;
  bool _checking = false;
  bool _invalidated = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _watchRevocations();
    _resolve();
    _timer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _resolve(),
    );
  }

  @override
  void didUpdateWidget(covariant RegisteredAuthorizedVisualView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visual.value != widget.visual.value ||
        oldWidget.context != widget.context ||
        oldWidget.resultsPort != widget.resultsPort ||
        oldWidget.visualPort != widget.visualPort) {
      unawaited(
        oldWidget.visualPort.releaseVisual(oldWidget.visual, oldWidget.context),
      );
      _generation++;
      _lease = null;
      _expiryTimer?.cancel();
      _checking = false;
      _invalidated = false;
      _watchRevocations();
      _resolve();
    }
    if ((widget.isLoading || widget.hasError) && _lease != null) {
      _hideAndRelease();
    }
  }

  void _watchRevocations() {
    _revocations?.cancel();
    try {
      _revocations = widget.resultsPort.watchRevocations(widget.context).listen(
        (event) {
          final lease = _lease;
          if (lease != null &&
              lease.results.any((ref) => ref.value == event.ref.value)) {
            _hideAndRelease();
          }
        },
        onError: (_) => _hideAndRelease(),
      );
    } catch (_) {
      _hideAndRelease();
    }
  }

  Future<void> _resolve() async {
    if (_checking || _invalidated || !mounted) return;
    final current = _lease;
    if (current != null && !current.expiresAt.isAfter(DateTime.now().toUtc())) {
      _hideAndRelease();
      return;
    }
    _checking = true;
    final generation = ++_generation;
    // A stored payload is never carried across an asynchronous authorization
    // check. A stalled or late response cannot extend visibility.
    if (_lease != null) {
      _expiryTimer?.cancel();
      setState(() => _lease = null);
    }
    try {
      widget.context.checkActive();
      final remaining = widget.context.deadlineUtc.difference(
        DateTime.now().toUtc(),
      );
      final allowed = remaining < const Duration(milliseconds: 900)
          ? remaining
          : const Duration(milliseconds: 900);
      if (allowed.isNegative || allowed == Duration.zero) {
        throw const OperationDeadlineExceeded();
      }
      final resolved = await widget.visualPort
          .resolveCurrentVisual(widget.visual, widget.context)
          .timeout(allowed);
      if (!mounted || generation != _generation) return;
      _checking = false;
      if (resolved is! EngineSuccess<RegisteredVisualLease> ||
          !resolved.value.expiresAt.isAfter(DateTime.now().toUtc())) {
        _hideAndRelease();
        return;
      }
      setState(() {
        _lease = resolved.value;
        _invalidated = false;
      });
      _scheduleExpiry(resolved.value);
    } catch (_) {
      if (!mounted || generation != _generation) return;
      _checking = false;
      _hideAndRelease();
    }
  }

  Future<void> _select(VisualSelectionRef ref) async {
    final generation = _generation;
    try {
      widget.context.checkActive();
      final result = await widget.visualPort
          .resolveSelection(widget.visual, ref, widget.context)
          .timeout(const Duration(milliseconds: 900));
      if (!mounted || generation != _generation) return;
      if (result is EngineSuccess<FilterIntent> &&
          VisualSelectionIntent.isValidResolvedIntent(
            result.value,
            visualId: _lease?.visualId ?? '',
          )) {
        widget.onFilterIntent?.call(result.value);
        return;
      }
      _hideAndRelease();
    } on Object {
      if (mounted && generation == _generation) _hideAndRelease();
    }
  }

  void _hideAndRelease() {
    if (!mounted || _invalidated) return;
    _generation++;
    _checking = false;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final previous = _lease;
    _lease = null;
    _invalidated = true;
    setState(() {});
    if (previous != null) {
      unawaited(widget.visualPort.releaseVisual(widget.visual, widget.context));
    }
  }

  void _scheduleExpiry(RegisteredVisualLease lease) {
    _expiryTimer?.cancel();
    final expiresAt = lease.expiresAt.isBefore(widget.context.deadlineUtc)
        ? lease.expiresAt
        : widget.context.deadlineUtc;
    final remaining = expiresAt.difference(DateTime.now().toUtc());
    if (remaining <= Duration.zero) {
      _hideAndRelease();
      return;
    }
    _expiryTimer = Timer(remaining, _hideAndRelease);
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _expiryTimer?.cancel();
    _revocations?.cancel();
    unawaited(widget.visualPort.releaseVisual(widget.visual, widget.context));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return Center(
        child: Semantics(
          liveRegion: true,
          label: 'Loading visual',
          child: const CircularProgressIndicator(),
        ),
      );
    }
    if (widget.hasError || _invalidated) {
      return const _RegisteredVisualStatus(
        icon: Icons.lock_outline,
        message: 'Authorized visual data is unavailable or revoked.',
      );
    }
    final lease = _lease;
    if (lease == null) {
      return const _RegisteredVisualStatus(
        icon: Icons.hourglass_top,
        message: 'Checking current visual authorization.',
      );
    }
    return widget.builder(context, lease, _select);
  }
}

final class _RegisteredVisualStatus extends StatelessWidget {
  const _RegisteredVisualStatus({required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon),
          const SizedBox(height: 8),
          Text(message),
        ],
      ),
    ),
  );
}
