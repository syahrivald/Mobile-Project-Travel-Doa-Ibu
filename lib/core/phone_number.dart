/// Merapikan nomor HP Indonesia menjadi format backend `08xxxxxxxxxx`.
///
/// `+62 812-3456-7890`, `62812…`, `0062812…`, dan `812…` semuanya menjadi
/// `0812…`. Nomor yang tidak dikenali dikembalikan tanpa spasi/tanda baca agar
/// validasi berikutnya yang menolaknya.
String normalizeIndonesianPhone(String raw) {
  var value = raw.trim().replaceAll(RegExp(r'[\s\-().]'), '');
  if (value.startsWith('+')) value = value.substring(1);
  if (value.startsWith('00')) value = value.substring(2);
  if (value.startsWith('62')) value = value.substring(2);
  // "+62 0812…" (nol ikut diketik setelah kode negara) maupun "812…".
  if (value.startsWith('8')) value = '0$value';
  return value;
}

/// True bila [value] sudah berformat nomor WhatsApp yang diterima backend.
bool isValidIndonesianMobile(String value) =>
    RegExp(r'^08[0-9]{8,11}$').hasMatch(value);
