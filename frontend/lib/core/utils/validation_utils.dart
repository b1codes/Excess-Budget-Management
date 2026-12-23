class ValidationUtils {
  /// The most the API stores: twelve digits, two of them decimals.
  static const maxAmount = 9999999999.99;

  /// Reads an amount of money the API will accept, or returns null.
  ///
  /// Stricter than [double.tryParse], which also reads "NaN", "Infinity",
  /// "1e400" and "-5". The first three can't even be sent as JSON.
  static double? parseAmount(String text) {
    final trimmed = text.trim();
    if (!RegExp(r'^(\d+\.?\d{0,2}|\.\d{1,2})$').hasMatch(trimmed)) return null;
    final amount = double.parse(trimmed);
    return amount <= maxAmount ? amount : null;
  }

  static String? validateAmount(String? value) {
    if (value == null || value.isEmpty) {
      return 'Amount is required';
    }
    final amount = double.tryParse(value);
    if (amount == null || !amount.isFinite || value.contains(RegExp('[eE]'))) {
      return 'Please enter a valid number';
    }
    if (amount <= 0) {
      return 'Amount must be greater than zero';
    }
    if (amount > maxAmount) {
      return 'Amount is too large';
    }

    // Check for more than 2 decimal places
    if (value.contains('.')) {
      final decimals = value.split('.')[1];
      if (decimals.length > 2) {
        return 'Maximum 2 decimal places allowed';
      }
    }

    return null;
  }

  static String? validateRequired(String? value, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    return null;
  }

  static String? validateSelection(dynamic value, String fieldName) {
    if (value == null) {
      return 'Please select a $fieldName';
    }
    return null;
  }
}
