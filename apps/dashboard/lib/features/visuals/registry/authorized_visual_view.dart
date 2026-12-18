import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

/// Revalidates every D03 result reference before rendering and while visible.
/// This gate accepts only a current AuthorizedVisualData envelope; VisualData
/// alone is not authority and fixture payloads are never painted as live.
final class AuthorizedVisualView extends StatefulWidget {
  const AuthorizedVisualView({
    super.key,
    required this.resultsPort,
    required this.context,
    required this.builder,
    this.data,
    this.isLoading = false,
    this.hasError = false,
  });

  final AuthorizedQueryResultsPort resultsPort;
  final OperationContext context;
  final AuthorizedVisualData? data;
  final bool isLoading;
  final bool hasError;
  final Widget Function(BuildContext context, VisualData data) builder;

  @override
  State<AuthorizedVisualView> createState() => _AuthorizedVisualViewState();
}

final class _AuthorizedVisualViewState extends State<AuthorizedVisualView> {
  StreamSubscription<QueryResultRevocation>? _revocations;
  Timer? _revalidationTimer;
  bool _authorized = false;
  bool _validating = false;
  bool _invalidated = false;
  int _validationGeneration = 0;

  @override
  void initState() {
    super.initState();
    _watchRevocations();
    _revalidate();
    _revalidationTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _revalidate(),
    );
  }

  @override
  void didUpdateWidget(covariant AuthorizedVisualView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.context != widget.context ||
        oldWidget.resultsPort != widget.resultsPort) {
      _validationGeneration++;
      _validating = false;
      _authorized = false;
      _invalidated = false;
      _watchRevocations();
      _revalidate();
    }
  }

  void _watchRevocations() {
    _revocations?.cancel();
    try {
      _revocations = widget.resultsPort
          .watchRevocations(widget.context)
          .listen(
            (event) {
              final refs = widget.data?.results ?? const <QueryResultRef>[];
              if (refs.any((ref) => ref.value == event.ref.value)) {
                _hideCurrentVisual();
              }
            },
            onError: (_) => _hideCurrentVisual(),
          );
    } catch (_) {
      _hideCurrentVisual();
    }
  }

  Future<void> _revalidate() async {
    final data = widget.data;
    if (_validating || _invalidated || data == null) return;
    _validating = true;
    final generation = ++_validationGeneration;
    var valid = true;
    try {
      widget.context.checkActive();
      final fields = data.data.fields;
      final state = fields['state'];
      if (data.data.schemaVersion != 1 ||
          fields['kind'] is! String ||
          (state != 'ready' && state != 'partial' && state != 'empty') ||
          data.results.isEmpty) {
        valid = false;
      }
      for (final ref in data.results) {
        if (!valid) break;
        final result = await widget.resultsPort.revalidateResult(
          ref,
          widget.context,
        );
        if (result is! EngineSuccess<void>) valid = false;
      }
      widget.context.checkActive();
    } catch (_) {
      valid = false;
    }
    if (!mounted || generation != _validationGeneration) return;
    _validating = false;
    if (!valid) {
      _invalidated = true;
      _authorized = false;
      setState(() {});
      return;
    }
    if (!_authorized) setState(() => _authorized = true);
  }

  void _hideCurrentVisual() {
    if (!mounted || _invalidated) return;
    _validationGeneration++;
    _invalidated = true;
    _authorized = false;
    setState(() {});
  }

  @override
  void dispose() {
    _validationGeneration++;
    _revalidationTimer?.cancel();
    _revocations?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (widget.hasError) {
      return const _VisualStatus(
        icon: Icons.error_outline,
        message: 'The visual could not be prepared.',
      );
    }
    final data = widget.data;
    if (data == null || _invalidated) {
      return const _VisualStatus(
        icon: Icons.lock_outline,
        message: 'Authorized visual data is unavailable or revoked.',
      );
    }
    if (!_authorized) {
      return const _VisualStatus(
        icon: Icons.hourglass_top,
        message: 'Checking current visual authorization.',
      );
    }
    return widget.builder(context, data.data);
  }
}

final class _VisualStatus extends StatelessWidget {
  const _VisualStatus({required this.icon, required this.message});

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
