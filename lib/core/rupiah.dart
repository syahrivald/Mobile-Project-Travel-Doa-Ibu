/// "Rp 12.500.000". Pecahan dibulatkan karena rupiah tidak memakai sen.
String formatRupiah(num amount) {
  final digits = amount.round().abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  return '${amount < 0 ? '-' : ''}Rp $buffer';
}

const List<String> _months = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus',
  'September', 'Oktober', 'November', 'Desember',
];

/// "12 Januari 2027", atau null bila [raw] bukan tanggal.
String? formatTanggal(String? raw) {
  final date = raw == null ? null : DateTime.tryParse(raw);
  return date == null ? null : formatDate(date);
}

String formatDate(DateTime date) => '${date.day} ${_months[date.month - 1]} ${date.year}';

/// "12 Januari 2027, 14.05" memakai zona waktu HP.
String formatDateTime(DateTime date) {
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${formatDate(local)}, ${two(local.hour)}.${two(local.minute)}';
}
