import 'package:material_ui/material_ui.dart';

enum VisualLoadState { loading, ready, partial, empty, stale, denied, error }

/// Presents explicit loading and failure states with live-region semantics.
final class VisualStatePanel extends StatelessWidget {
  const VisualStatePanel({
    required this.state,
    required this.child,
    this.message,
    super.key,
  });

  final VisualLoadState state;
  final Widget child;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return switch (state) {
      VisualLoadState.ready => child,
      VisualLoadState.partial => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          VisualStateMessage(
            icon: Icons.warning_amber_outlined,
            message: message ?? 'Showing partial data',
          ),
          child,
        ],
      ),
      VisualLoadState.stale => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          VisualStateMessage(
            icon: Icons.schedule,
            message: message ?? 'Showing stale data',
          ),
          child,
        ],
      ),
      VisualLoadState.loading => const VisualStateMessage(
        icon: Icons.hourglass_empty,
        message: 'Loading',
        busy: true,
      ),
      VisualLoadState.empty => VisualStateMessage(
        icon: Icons.inbox_outlined,
        message: message ?? 'No data',
      ),
      VisualLoadState.denied => VisualStateMessage(
        icon: Icons.lock_outline,
        message: message ?? 'Data is not available for this role',
      ),
      VisualLoadState.error => VisualStateMessage(
        icon: Icons.error_outline,
        message: message ?? 'Unable to display this visual',
      ),
    };
  }
}

final class VisualStateMessage extends StatelessWidget {
  const VisualStateMessage({
    required this.icon,
    required this.message,
    this.busy = false,
    super.key,
  });

  final IconData icon;
  final String message;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      label: message,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 18),
            const SizedBox(width: 8),
            Flexible(child: Text(message)),
          ],
        ),
      ),
    );
  }
}
