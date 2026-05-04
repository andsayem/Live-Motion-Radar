class MovingAverageFilter {
  final int windowSize;
  final List<double> _values = [];

  MovingAverageFilter({this.windowSize = 10});

  double add(double value) {
    _values.add(value);
    if (_values.length > windowSize) {
      _values.removeAt(0);
    }
    return average;
  }

  double get average {
    if (_values.isEmpty) return 0.0;
    return _values.reduce((a, b) => a + b) / _values.length;
  }

  void clear() {
    _values.clear();
  }
}
