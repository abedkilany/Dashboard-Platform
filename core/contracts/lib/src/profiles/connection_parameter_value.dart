/// Closed set of scalar connection parameter values; secret bytes are excluded.
sealed class ConnectionParameterValue {
  const ConnectionParameterValue();
}

final class TextParameterValue extends ConnectionParameterValue {
  const TextParameterValue(this.value);
  final String value;
}

final class IntegerParameterValue extends ConnectionParameterValue {
  const IntegerParameterValue(this.value);
  final int value;
}

final class DecimalParameterValue extends ConnectionParameterValue {
  const DecimalParameterValue(this.value);
  final double value;
}

final class BooleanParameterValue extends ConnectionParameterValue {
  const BooleanParameterValue(this.value);
  final bool value;
}

final class UriParameterValue extends ConnectionParameterValue {
  const UriParameterValue(this.value);
  final Uri value;
}
