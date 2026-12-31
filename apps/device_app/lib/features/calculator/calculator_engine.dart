/// Pure arithmetic engine for the device calculator. No Flutter imports, so it
/// can be unit-tested directly.
library;

class CalculatorEngine {
  String _display = '0';
  String _history = '';
  num? _accumulator;
  String? _pendingOp;
  bool _startNewNumber = true;
  bool _locked = false;

  String get display => _display;
  String get history => _history;
  bool get isError => _locked;

  void clear() {
    _display = '0';
    _history = '';
    _accumulator = null;
    _pendingOp = null;
    _startNewNumber = true;
    _locked = false;
  }

  void inputDigit(String digit) {
    assert(digit.length == 1 && '0123456789'.contains(digit));
    if (_locked) clear();
    if (_startNewNumber || _display == '0') {
      _display = digit;
      _startNewNumber = false;
    } else if (_display.replaceAll('-', '').length < 12) {
      _display += digit;
    }
  }

  void inputDecimal() {
    if (_locked) clear();
    if (_startNewNumber) {
      _display = '0.';
      _startNewNumber = false;
      return;
    }
    if (!_display.contains('.')) _display = '$_display.';
  }

  void backspace() {
    if (_locked || _startNewNumber) return;
    if (_display.length <= 1 || (_display.length == 2 && _display.startsWith('-'))) {
      _display = '0';
      _startNewNumber = true;
      return;
    }
    _display = _display.substring(0, _display.length - 1);
  }

  void toggleSign() {
    if (_locked) return;
    if (_display == '0' || _display == '0.') return;
    _display = _display.startsWith('-')
        ? _display.substring(1)
        : '-$_display';
  }

  void percent() {
    if (_locked) return;
    final value = num.tryParse(_display) ?? 0;
    _display = _format(value / 100);
    _startNewNumber = true;
  }

  void inputOperator(String op) {
    assert(const ['+', '-', '×', '÷'].contains(op));
    if (_locked) return;
    if (_pendingOp != null && !_startNewNumber) {
      _evaluate();
      if (_locked) return;
    }
    _accumulator = num.tryParse(_display) ?? 0;
    _pendingOp = op;
    _history = '${_format(_accumulator!)} $op';
    _startNewNumber = true;
  }

  void equals() {
    if (_locked || _pendingOp == null) return;
    _evaluate();
  }

  void _evaluate() {
    final left = _accumulator ?? 0;
    final right = num.tryParse(_display) ?? 0;
    final op = _pendingOp;
    num result;
    switch (op) {
      case '+':
        result = left + right;
      case '-':
        result = left - right;
      case '×':
        result = left * right;
      case '÷':
        if (right == 0) {
          _fail('Cannot divide by zero');
          return;
        }
        result = left / right;
      default:
        return;
    }
    final formatted = _format(result);
    _history = '${_format(left)} $op ${_format(right)} =';
    _display = formatted;
    _accumulator = result;
    _pendingOp = null;
    _startNewNumber = true;
  }

  void _fail(String message) {
    _display = message;
    _history = '';
    _locked = true;
    _pendingOp = null;
    _accumulator = null;
    _startNewNumber = true;
  }

  /// Trims floating-point noise and avoids scientific notation for the values a
  /// handheld calculator is expected to show.
  static String _format(num value) {
    if (value == value.roundToDouble() && value.abs() < 1e15) {
      return value.round().toString();
    }
    var text = value.toStringAsFixed(9);
    text = text.replaceFirst(RegExp(r'0+$'), '');
    text = text.replaceFirst(RegExp(r'\.$'), '');
    return text;
  }
}
