import 'package:dashboard_app/features/visuals/tabular/visual_metric_cards.dart';
import 'package:dashboard_app/features/visuals/tabular/visual_state_panel.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test/test.dart';

FormatSpec _format(String kind) =>
    FormatSpec(schemaVersion: 1, fields: <String, Object?>{'kind': kind});

String _formatValue(Object value, FormatSpec format, LocaleTag _) {
  if (format.fields['kind'] == 'currency') {
    final currency = format.fields['currency'];
    if (currency is! Map || currency['code'] is! String) {
      throw const FormatException('Currency code is required.');
    }
  }
  return switch (value) {
    DecimalValue(:final value) => 'formatted:$value',
    IntegerValue(:final value) => 'formatted:$value',
    NullValue() => '—',
    _ => 'formatted',
  };
}

Widget _buildCard(Widget widget) {
  final context = _BuildContext();
  // Structural fixture only. No widget tree is mounted by this unit test.
  // ignore: invalid_use_of_protected_member
  final metric = (widget as StatelessWidget).build(context);
  // ignore: invalid_use_of_protected_member
  return (metric as StatelessWidget).build(context);
}

Semantics _readySemantics(Widget built) => built as Semantics;

Column _cardColumn(Widget built) {
  final outer = built is Semantics ? built.child! : built;
  final card = outer as Card;
  final cardChild = card.child!;
  final content = cardChild is Semantics ? cardChild.child! : cardChild;
  return (content as Padding).child as Column;
}

void main() {
  group('metric visual cards', () {
    test('KPI includes formatted value, comparator and status accessibly', () {
      final built = _buildCard(
        KpiVisualCard(
          title: 'Revenue',
          state: VisualLoadState.ready,
          value: const DecimalValue('12.50'),
          format: _format('number'),
          comparison: const DecimalValue('10.00'),
          comparisonFormat: _format('number'),
          statusLabel: 'On target',
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      final label = _readySemantics(built).properties.label!;
      expect(label, contains('Revenue'));
      expect(label, contains('formatted:12.50'));
      expect(label, contains('Comparison formatted:10.00'));
      expect(label, contains('On target'));
    });
    test('numeric card adds its unit to the accessible value', () {
      final built = _buildCard(
        NumericVisualCard(
          title: 'Net weight',
          state: VisualLoadState.ready,
          value: const IntegerValue(3),
          unit: 'kg',
          format: _format('number'),
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      expect(
        _readySemantics(built).properties.label,
        'Net weight. formatted:3 kg',
      );
    });
    test('missing value stays explicit and never calls formatter as zero', () {
      var formatterCalls = 0;
      final built = _buildCard(
        NumericVisualCard(
          title: 'Open cases',
          state: VisualLoadState.ready,
          format: _format('number'),
          locale: const LocaleTag('en-US'),
          formatValue: (value, format, locale) {
            formatterCalls++;
            return _formatValue(value, format, locale);
          },
        ),
      );

      final label = _readySemantics(built).properties.label!;
      expect(label, contains('No value'));
      expect(label, isNot(contains('0')));
      expect(formatterCalls, 0);
    });

    test('typed null uses the configured null display instead of zero', () {
      final built = _buildCard(
        KpiVisualCard(
          title: 'Margin',
          state: VisualLoadState.ready,
          value: const NullValue(),
          format: _format('number'),
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      final label = _readySemantics(built).properties.label!;
      expect(label, contains('—'));
      expect(label, isNot(contains('0')));
    });

    test('partial KPI retains value and announces the incomplete state', () {
      final built = _buildCard(
        KpiVisualCard(
          title: 'Revenue',
          state: VisualLoadState.partial,
          value: const DecimalValue('12.5'),
          message: 'Some pages are still missing.',
          format: _format('number'),
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      final label = _readySemantics(built).properties.label!;
      expect(label, contains('formatted:12.5'));
      expect(label, contains('Some pages are still missing.'));
      expect(
        _cardColumn(built).children
            .whereType<VisualStateMessage>()
            .single
            .message,
        'Some pages are still missing.',
      );
    });

    test('error KPI does not render a value and exposes the source error', () {
      final built = _buildCard(
        KpiVisualCard(
          title: 'Revenue',
          state: VisualLoadState.error,
          value: const DecimalValue('99'),
          message: 'Source query failed.',
          format: _format('number'),
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      expect(built, isA<Card>());
      final column = _cardColumn(built);
      expect(
        column.children.whereType<Text>().map((text) => text.data),
        isNot(contains('formatted:99')),
      );
      final state = column.children.whereType<VisualStatePanel>().single;
      expect(state.state, VisualLoadState.error);
      expect(state.message, 'Source query failed.');
    });

    test('invalid currency format becomes an explicit card error', () {
      final built = _buildCard(
        NumericVisualCard(
          title: 'Gross profit',
          state: VisualLoadState.ready,
          value: const DecimalValue('10'),
          format: FormatSpec(
            schemaVersion: 1,
            fields: const <String, Object?>{'kind': 'currency'},
          ),
          locale: const LocaleTag('en-US'),
          formatValue: _formatValue,
        ),
      );

      expect(built, isA<Card>());
      final label = (((built as Card).child! as Semantics).properties.label)!;
      expect(label, 'Gross profit. Unable to display this visual.');
      final state = _cardColumn(built).children
          .whereType<VisualStatePanel>()
          .single;
      expect(state.state, VisualLoadState.error);
      expect(state.message, 'Value format is invalid.');
    });

    test('empty and denied cards retain accessible state messages', () {
      for (final state in <VisualLoadState>[
        VisualLoadState.empty,
        VisualLoadState.denied,
      ]) {
        final built = _buildCard(
          KpiVisualCard(
            title: 'Orders',
            state: state,
            value: const IntegerValue(42),
            message: 'Explicit status.',
            format: _format('number'),
            locale: const LocaleTag('en-US'),
            formatValue: _formatValue,
          ),
        );

        final column = _cardColumn(built);
        expect(
          column.children.whereType<VisualStatePanel>().single.message,
          'Explicit status.',
        );
        expect(
          column.children.whereType<Text>().map((text) => text.data),
          isNot(contains('formatted:42')),
        );
      }
    });
  });
}

final class _BuildContext implements BuildContext {
  _BuildContext() {
    final theme = Theme(data: ThemeData(), child: const SizedBox.shrink());
    _inheritedTheme = theme.build(this);
  }

  late final Widget _inheritedTheme;

  @override
  T? dependOnInheritedWidgetOfExactType<T extends InheritedWidget>({
    Object? aspect,
  }) {
    final theme = _inheritedTheme;
    return theme is T ? theme : null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
