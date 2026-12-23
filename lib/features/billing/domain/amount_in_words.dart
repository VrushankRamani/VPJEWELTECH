/// Simple Indian-system number-to-words converter for invoice totals.
///
/// Uses integer rupees and paise only (no floating-point math).
String formatInrInWords(int totalPaise) {
  if (totalPaise == 0) return 'Rupees Zero Only';
  final isNegative = totalPaise < 0;
  final absPaise = totalPaise.abs();
  final rupees = absPaise ~/ 100;
  final paise = absPaise % 100;

  final rupeeWords = _convertIndian(rupees);
  final prefix = isNegative ? 'Minus ' : '';
  if (paise == 0) {
    return '${prefix}Rupees $rupeeWords Only';
  }
  return '${prefix}Rupees $rupeeWords and ${_convertBelowHundred(paise)} Paise Only';
}

const _ones = [
  '',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
  'Eleven',
  'Twelve',
  'Thirteen',
  'Fourteen',
  'Fifteen',
  'Sixteen',
  'Seventeen',
  'Eighteen',
  'Nineteen',
];

const _tens = [
  '',
  '',
  'Twenty',
  'Thirty',
  'Forty',
  'Fifty',
  'Sixty',
  'Seventy',
  'Eighty',
  'Ninety',
];

String _convertBelowHundred(int n) {
  if (n < 20) return _ones[n];
  final t = _tens[n ~/ 10];
  final o = _ones[n % 10];
  return o.isEmpty ? t : '$t $o';
}

String _convertBelowThousand(int n) {
  if (n < 100) return _convertBelowHundred(n);
  final h = _ones[n ~/ 100];
  final rem = n % 100;
  return rem == 0 ? '$h Hundred' : '$h Hundred ${_convertBelowHundred(rem)}';
}

String _convertIndian(int n) {
  if (n == 0) return 'Zero';
  final parts = <String>[];

  final crore = n ~/ 10000000;
  n %= 10000000;
  if (crore > 0) parts.add('${_convertIndian(crore)} Crore');

  final lakh = n ~/ 100000;
  n %= 100000;
  if (lakh > 0) parts.add('${_convertBelowHundred(lakh)} Lakh');

  final thousand = n ~/ 1000;
  n %= 1000;
  if (thousand > 0) parts.add('${_convertBelowHundred(thousand)} Thousand');

  if (n > 0) parts.add(_convertBelowThousand(n));
  return parts.join(' ');
}
