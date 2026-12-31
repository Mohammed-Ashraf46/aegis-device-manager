import 'package:flutter_test/flutter_test.dart';

import 'package:device_app/features/calculator/calculator_engine.dart';

void main() {
  late CalculatorEngine calc;

  setUp(() => calc = CalculatorEngine());

  void type(String keys) {
    for (final key in keys.split('')) {
      if (key == '.') {
        calc.inputDecimal();
      } else if ('0123456789'.contains(key)) {
        calc.inputDigit(key);
      } else {
        calc.inputOperator(key);
      }
    }
  }

  test('starts at zero', () {
    expect(calc.display, '0');
  });

  test('adds two numbers', () {
    type('12+8');
    calc.equals();
    expect(calc.display, '20');
  });

  test('chains operations left to right', () {
    type('2+3×4');
    calc.equals();
    expect(calc.display, '20'); // chained: (2+3)*4
  });

  test('handles decimals without floating point noise', () {
    type('0.1+0.2');
    calc.equals();
    expect(calc.display, '0.3');
  });

  test('division by zero is an error until cleared', () {
    type('7÷0');
    calc.equals();
    expect(calc.isError, isTrue);
    expect(calc.display, contains('divide by zero'));
    type('5');
    expect(calc.isError, isFalse);
    expect(calc.display, '5');
  });

  test('backspace removes the last digit', () {
    type('123');
    calc.backspace();
    expect(calc.display, '12');
  });

  test('toggle sign flips the current value', () {
    type('42');
    calc.toggleSign();
    expect(calc.display, '-42');
    calc.toggleSign();
    expect(calc.display, '42');
  });

  test('percent converts the current entry', () {
    type('50');
    calc.percent();
    expect(calc.display, '0.5');
  });

  test('operator after equals continues from the result', () {
    type('2+2');
    calc.equals();
    type('+5');
    calc.equals();
    expect(calc.display, '9');
  });

  test('repeated operators do not consume the number', () {
    type('5+×2');
    calc.equals();
    expect(calc.display, '10');
  });
}
