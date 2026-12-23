import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/utils/validation_utils.dart';

void main() {
  // Regression: these parse as doubles, but the API can't store them, and the
  // first few can't even be written as JSON.
  const notMoney = ['NaN', 'Infinity', '-Infinity', '1e400', '1e5', '1e-9'];

  group('validateAmount', () {
    for (final text in ['0.01', '12.5', '9999999999.99']) {
      test('accepts "$text"', () {
        expect(ValidationUtils.validateAmount(text), isNull);
      });
    }
    for (final text in [
      ...notMoney,
      '',
      'abc',
      '1,234.56',
      '0',
      '-1',
      '1.234',
    ]) {
      test('rejects "$text"', () {
        expect(ValidationUtils.validateAmount(text), isNotNull);
      });
    }
    test('rejects more than the API can store', () {
      expect(
        ValidationUtils.validateAmount('10000000000'),
        'Amount is too large',
      );
    });
  });

  group('parseAmount', () {
    for (final (text, amount) in [
      ('0', 0.0),
      ('.5', 0.5),
      ('12.', 12.0),
      (' 12.50 ', 12.5),
      ('9999999999.99', 9999999999.99),
    ]) {
      test('reads "$text"', () {
        expect(ValidationUtils.parseAmount(text), amount);
      });
    }
    for (final text in [
      ...notMoney,
      '',
      '.',
      'abc',
      '1,234.56',
      '-1',
      '1.234',
      '10000000000',
    ]) {
      test('refuses "$text"', () {
        expect(ValidationUtils.parseAmount(text), isNull);
      });
    }
  });
}
