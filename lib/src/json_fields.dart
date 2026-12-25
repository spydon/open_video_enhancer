/// Reads fields of JSON that another program wrote.
extension JsonFields on Map<String, Object?> {
  /// The value of [name], null when it is left out.
  ///
  /// Throws a [FormatException] when it is not a [T].
  T? field<T extends Object>(String name) => switch (this[name]) {
    null => null,
    final T value => value,
    final value => throw FormatException('"$value" is not a value for $name.'),
  };
}
