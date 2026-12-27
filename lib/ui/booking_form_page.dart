import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/smooth_page_route.dart';
import '../main.dart';
import '../models/models.dart';
import '../services/travel_api.dart';

class BookingFormPage extends StatefulWidget {
  const BookingFormPage({
    super.key,
    required this.package,
    required this.api,
    this.initialSelectedGroup,
    this.initialRoomType,
    this.initialRoomPrice,
  });

  final TravelPackage package;
  final TravelApi api;
  final DepartureGroupItem? initialSelectedGroup;
  final String? initialRoomType;
  final double? initialRoomPrice;

  @override
  State<BookingFormPage> createState() => _BookingFormPageState();
}

class _BookingFormPageState extends State<BookingFormPage> {
  int _currentStep = 1; // 1: Data Diri, 2: Detail Pesanan, 3: Pembayaran (Step 4 di UI)

  // Step 1 Controllers
  final _nameController = TextEditingController();
  final _nikController = TextEditingController();
  final _passportController = TextEditingController();
  final _whatsappController = TextEditingController();
  final _emailController = TextEditingController();
  final _cityController = TextEditingController(text: 'Jakarta');
  DateTime? _birthDate;

  // Step 2 State
  DepartureGroupItem? _selectedGroup;
  DateTime? _preferredDate;
  String? _selectedRoom;
  double _roomPrice = 0.0;
  int _adultCount = 1;
  int _childCount = 0;

  late final List<Map<String, dynamic>> _roomOptions;

  // Payment preference saved with the booking; payment itself happens later.
  bool _isDpSelected = false;

  bool _isSubmitting = false;
  bool _termsAccepted = false;
  String? _inlineError;

  @override
  void initState() {
    super.initState();

    // Dynamic Room Options HANYA dari pricing backend
    final pricing = widget.package.pricing;
    final List<Map<String, dynamic>> options = [];
    if (pricing != null && pricing.isNotEmpty) {
      for (final entry in pricing.entries) {
        if (entry.value is num && (entry.value as num) > 0) {
          final rawKey = entry.key.toLowerCase().trim();
          final String displayName = rawKey == 'quad'
              ? 'Quad'
              : (rawKey == 'triple'
                  ? 'Triple'
                  : (rawKey == 'double' ? 'Double' : entry.key));
          final double price = (entry.value as num).toDouble();
          final String capacity = rawKey == 'quad'
              ? '4 org / kamar'
              : (rawKey == 'triple'
                  ? '3 org / kamar'
                  : (rawKey == 'double' ? '2 org / kamar' : ''));
          options.add({
            'key': entry.key,
            'name': displayName,
            'label': displayName,
            'capacity': capacity,
            'price': price,
            'formatted': 'Rp ${_formatPriceCompact(price)}',
          });
        }
      }
    }
    _roomOptions = options;

    // Auto-fill dari user login jika tersedia
    final user = TravelApi.currentUser;
    if (user != null) {
      _nameController.text = user.name;
      _emailController.text = user.email;
      if (user.phone != null && user.phone!.isNotEmpty) {
        _whatsappController.text = user.phone!;
      }
    }

    // Inisialisasi room & price
    if (_roomOptions.isNotEmpty) {
      if (widget.initialRoomType != null) {
        final match = _roomOptions.firstWhere(
          (o) => o['name'] == widget.initialRoomType || o['key'] == widget.initialRoomType,
          orElse: () => _roomOptions.first,
        );
        _selectedRoom = match['name'] as String;
        _roomPrice = (match['price'] as num).toDouble();
      } else {
        _selectedRoom = _roomOptions.first['name'] as String;
        _roomPrice = (_roomOptions.first['price'] as num).toDouble();
      }
    } else {
      _selectedRoom = null;
      _roomPrice = widget.package.startingPrice ?? 0.0;
    }

    if (widget.initialSelectedGroup != null) {
      _selectedGroup = widget.initialSelectedGroup;
    } else if (widget.package.departureGroups.isNotEmpty) {
      final firstOpen = widget.package.departureGroups.indexWhere((g) => !g.isFull,
      );
      _selectedGroup = firstOpen != -1
          ? widget.package.departureGroups[firstOpen]
          : widget.package.departureGroups.first;
    } else {
      _preferredDate = widget.package.departureDate ?? DateTime.now().add(const Duration(days: 30));
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nikController.dispose();
    _passportController.dispose();
    _whatsappController.dispose();
    _emailController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  int get _totalParticipants => _adultCount + _childCount;
  double get _totalPrice => _roomPrice * _totalParticipants;
  double get _dpPerPerson =>
      (widget.package.startingPrice != null && widget.package.startingPrice! < 20000000)
          ? (widget.package.startingPrice! * 0.3).roundToDouble()
          : 10000000.0;
  double get _payableAmount => _isDpSelected ? (_dpPerPerson * _totalParticipants) : _totalPrice;

  // Navigasi Step
  void _goToStep(int step) {
    setState(() {
      _inlineError = null;
      _currentStep = step;
    });
  }

  /// Validasi Step 2 (Data Diri) sebelum ke ringkasan.
  void _onDataDiriNext() {
    if (_nameController.text.trim().isEmpty) {
      setState(() => _inlineError = 'Nama Lengkap wajib diisi.');
      return;
    }
    if (_nikController.text.trim().length < 16) {
      setState(() => _inlineError = 'NIK harus 16 digit.');
      return;
    }
    if (_whatsappController.text.trim().isEmpty) {
      setState(() => _inlineError = 'Nomor WhatsApp wajib diisi.');
      return;
    }
    // Normalisasi WhatsApp jika diawali 62 atau +62
    var wa = _whatsappController.text.trim();
    if (wa.startsWith('+62')) {
      wa = '08${wa.substring(3)}';
    } else if (wa.startsWith('62')) {
      wa = '08${wa.substring(2)}';
    }
    _whatsappController.text = wa;

    if (!RegExp(r'^08[0-9]{8,11}$').hasMatch(wa)) {
      setState(() => _inlineError = 'Format WhatsApp tidak valid (contoh: 08123456789).',
      );
      return;
    }

    if (_emailController.text.trim().isEmpty || !_emailController.text.contains('@')) {
      setState(() => _inlineError = 'Email tidak valid.');
      return;
    }

    _goToStep(3);
  }

  /// Validasi Step 1 (Jadwal & Jumlah) sebelum ke data diri.
  void _onScheduleNext() {
    if (widget.package.departureGroups.isNotEmpty && _selectedGroup == null) {
      setState(() => _inlineError = 'Pilih jadwal keberangkatan.');
      return;
    }
    if (_selectedGroup != null && _selectedGroup!.isFull) {
      setState(() => _inlineError = 'Jadwal rombongan yang dipilih sudah penuh.',
      );
      return;
    }
    if (_selectedGroup != null &&
        _selectedGroup!.remainingQuota != null &&
        _totalParticipants > _selectedGroup!.remainingQuota!) {
      setState(() => _inlineError = 'Sisa kuota hanya ${_selectedGroup!.remainingQuota} peserta.',
      );
      return;
    }
    if (_totalParticipants < 1) {
      setState(() => _inlineError = 'Jumlah jemaah minimal 1 orang.');
      return;
    }

    _goToStep(2);
  }

  Future<void> _submitBooking() async {
    if (!_termsAccepted) {
      setState(() => _inlineError = 'Centang persetujuan Syarat & Ketentuan sebelum mengirim.');
      return;
    }
    setState(() {
      _isSubmitting = true;
      _inlineError = null;
    });

    try {
      final roomText = _selectedRoom != null ? 'Tipe Kamar: $_selectedRoom. ' : '';
      final specialNotes = '$roomText'
          'NIK: ${_nikController.text.trim()}, '
          'Paspor: ${_passportController.text.trim()}, '
          'Tgl Lahir: ${_birthDate != null ? "${_birthDate!.day}/${_birthDate!.month}/${_birthDate!.year}" : "-"}.';

      final request = BookingRequest(
        packageCategoryId: widget.package.category?.id ?? 1,
        packageId: widget.package.id,
        departureGroupId: _selectedGroup?.id,
        roomType: _selectedRoom,
        customerName: _nameController.text.trim(),
        customerWhatsapp: _whatsappController.text.trim(),
        customerEmail: _emailController.text.trim(),
        customerCity: _cityController.text.trim().isNotEmpty ? _cityController.text.trim() : 'Jakarta',
        participants: _totalParticipants,
        preferredDate: _selectedGroup == null ? _preferredDate : null,
        specialRequests: specialNotes,
        contactPreference: 'whatsapp',
        paymentType: _isDpSelected ? 'dp' : 'full',
      );

      final result = await widget.api.submitBooking(request);
      final booking = result['data'] as Map<String, dynamic>;
      final bookingCode = booking['booking_code'] as String?;

      if (!mounted) return;
      _showSuccessDialog(result['message'] as String, bookingCode);
    } on ApiException catch (e) {
      if (!mounted) return;
      var err = e.message;
      if (e.errors.isNotEmpty) {
        if (e.errors.containsKey('room_type') && e.errors['room_type']!.isNotEmpty) {
          err = e.errors['room_type']!.first;
        } else {
          final firstList = e.errors.values.first;
          if (firstList.isNotEmpty) err = firstList.first;
        }
      }
      setState(() => _inlineError = err);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err), backgroundColor: Colors.red.shade700),
      );
    } catch (_) {
      if (!mounted) return;
      const err = 'Terjadi kesalahan jaringan saat memproses pesanan.';
      setState(() => _inlineError = err);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(err), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showSuccessDialog(String message, String? bookingCode) {
    final canOpenOrders = widget.api.client.token?.isNotEmpty == true;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  color: Color(0xFFECC485),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, size: 36, color: Color(0xFF1F1F1F),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Pemesanan Berhasil!',
                style: TextStyle(
                  color: Color(0xFF1F1F1F),
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF555B60), fontSize: 13, height: 1.4,
                ),
              ),
              if (bookingCode != null && bookingCode.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Kode pemesanan: $bookingCode',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF1F1F1F),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  if (canOpenOrders) {
                  Navigator.of(context).pushAndRemoveUntil(
                    SmoothPageRoute(
                      page: MainScreen(
                        api: widget.api,
                        initialIndex: 1,
                          initialTicketId: bookingCode,
                      ),
                    ),
                    (route) => false,
                  );
                  } else {
                    Navigator.of(context).pop();
                    Navigator.of(context).pop();
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFECC485),
                  foregroundColor: const Color(0xFF1F1F1F),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  canOpenOrders ? 'Lihat Pesanan Saya' : 'Selesai', style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFDFBF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFDFBF7),
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF1F1F1F)),
          onPressed: () {
            if (_currentStep > 1) {
              _goToStep(_currentStep - 1);
            } else {
              Navigator.pop(context);
            }
          },
        ),
        title: const Text(
          'Selesaikan Pesananmu',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF1F1F1F),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 8),
            _buildStepperHeader(),
            if (_inlineError != null)
              Container(
                margin: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDE8E8),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF8B4B4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, size: 18, color: Color(0xFFEF4444),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _inlineError!,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 320),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.08, 0.0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<int>(_currentStep),
                  child: _buildStepBody(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Stepper Header (1. Jadwal & Jumlah, 2. Data Diri, 3. Konfirmasi, 4. Pembayaran)
  Widget _buildStepperHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 500,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildStepCircle(
                stepNumber: 1,
                label: 'Jadwal & Jumlah',
                isCompleted: _currentStep > 1,
                isActive: _currentStep == 1,
              ),
              _buildStepDivider(isCompleted: _currentStep > 1),
              _buildStepCircle(
                stepNumber: 2,
                label: 'Data Diri',
                isCompleted: _currentStep > 2,
                isActive: _currentStep == 2,
              ),
              _buildStepDivider(isCompleted: _currentStep > 2),
              _buildStepCircle(
                stepNumber: 3,
                label: 'Konfirmasi',
                isCompleted: _currentStep == 3,
                isActive: false,
              ),
              _buildStepDivider(isCompleted: _currentStep == 3),
              _buildStepCircle(
                stepNumber: 4,
                label: 'Pembayaran',
                isCompleted: false,
                isActive: _currentStep == 3, // Step 3 logic adalah Layar Pembayaran
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepCircle({
    required int stepNumber,
    required String label,
    required bool isCompleted,
    required bool isActive,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: (isCompleted || isActive) ? const Color(0xFFECC485) : Colors.white,
            border: Border.all(
              color: (isCompleted || isActive) ? const Color(0xFFECC485) : const Color(0xFFE2E8F0),
              width: 1.5,
            ),
          ),
          child: Center(
            child: isCompleted
                ? const Icon(Icons.check, size: 16, color: Color(0xFF1F1F1F))
                : Text(
                    '$stepNumber',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isActive ? const Color(0xFF1F1F1F) : const Color(0xFF94A3B8),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: (isActive || isCompleted) ? FontWeight.bold : FontWeight.w500,
            color: (isActive || isCompleted) ? const Color(0xFF1F1F1F) : const Color(0xFF94A3B8),
          ),
        ),
      ],
    );
  }

  Widget _buildStepDivider({required bool isCompleted}) {
    return Expanded(
      child: Container(
        height: 1.5,
        margin: const EdgeInsets.only(bottom: 18),
        color: isCompleted ? const Color(0xFFECC485) : const Color(0xFFE2E8F0),
      ),
    );
  }

  Widget _buildStepBody() {
    // UX-09: tanggal/jumlah lebih dulu, data pribadi (NIK/paspor) setelahnya.
    if (_currentStep == 1) {
      return _buildStep2DetailPesanan();
    } else if (_currentStep == 2) {
      return _buildStep1DataDiri();
    } else {
      return _buildStep3Pembayaran();
    }
  }

  // ---- STEP 1: DATA DIRI ----
  Widget _buildStep1DataDiri() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        _buildInputField(
          label: 'Nama Lengkap (sesuai paspor) *',
          hint: 'nama sesuai KTP',
          icon: Icons.person_outline,
          controller: _nameController,
        ),
        const SizedBox(height: 16),
        _buildInputField(
          label: 'NIK *',
          hint: 'masukkan 16 digit NIK',
          icon: Icons.badge_outlined,
          controller: _nikController,
          keyboardType: TextInputType.number,
        ),
        const SizedBox(height: 16),
        // Tanggal Lahir Field
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tanggal Lahir *',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
              ),
            ),
            const SizedBox(height: 8),
            InkWell(
              onTap: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _birthDate ?? DateTime(1995, 1, 1),
                  firstDate: DateTime(1920),
                  lastDate: now,
                  builder: (context, child) {
                    return Theme(
                      data: ThemeData.light().copyWith(
                        colorScheme: const ColorScheme.light(
                          primary: Color(0xFFECC485),
                          onPrimary: Color(0xFF1F1F1F),
                          surface: Colors.white,
                          onSurface: Color(0xFF1F1F1F),
                        ),
                      ),
                      child: child!,
                    );
                  },
                );
                if (picked != null) {
                  setState(() => _birthDate = picked);
                }
              },
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 20, color: Color(0xFF72787D),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _birthDate != null
                            ? '${_birthDate!.day.toString().padLeft(2, '0')}/${_birthDate!.month.toString().padLeft(2, '0')}/${_birthDate!.year}'
                            : 'DD/MM/YYYY',
                        style: TextStyle(
                          fontSize: 14,
                          color: _birthDate != null ? const Color(0xFF1F1F1F) : const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down, color: Color(0xFF72787D),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildInputField(
          label: 'Nomor Paspor *',
          hint: 'Contoh: C1234567',
          icon: Icons.contact_mail_outlined,
          controller: _passportController,
        ),
        const SizedBox(height: 16),
        _buildInputField(
          label: 'Nomor WhatsApp *',
          hint: '+62 8XXX XXXX XXX',
          icon: Icons.phone_outlined,
          controller: _whatsappController,
          keyboardType: TextInputType.phone,
        ),
        const SizedBox(height: 16),
        _buildInputField(
          label: 'Email *',
          hint: 'nama@gmail.com',
          icon: Icons.mail_outline,
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 16),
        _buildInputField(
          label: 'Kota Domisili *',
          hint: 'Jakarta',
          icon: Icons.location_city_outlined,
          controller: _cityController,
        ),
        const SizedBox(height: 28),
        ElevatedButton(
          onPressed: _onDataDiriNext,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFECC485),
            foregroundColor: const Color(0xFF1F1F1F),
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100),
            ),
          ),
          child: const Text(
            'Lanjut ke Konfirmasi',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  // ---- STEP 2: DETAIL PESANAN ----
  Widget _buildStep2DetailPesanan() {
    final subtotal = _roomPrice * _totalParticipants;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        // Package Summary Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: widget.package.image != null && widget.package.image!.isNotEmpty
                    ? Image.network(
                        widget.package.image!,
                        width: 60,
                        height: 60,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 60,
                          height: 60,
                          color: const Color(0xFFEFE8DE),
                          child: const Icon(Icons.image, color: Colors.grey),
                        ),
                      )
                    : Image.asset(
                        'assets/images/mecca.jpg',
                        width: 60,
                        height: 60,
                        fit: BoxFit.cover,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.package.name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1F1F1F),
                      ),
                    ),
                    if (widget.package.duration != null || widget.package.airline != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (widget.package.duration != null && widget.package.duration!.isNotEmpty) widget.package.duration!,
                          if (widget.package.airline != null && widget.package.airline!.isNotEmpty) widget.package.airline!,
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12, color: Color(0xFF72787D),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Jadwal Keberangkatan Section
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Jadwal Keberangkatan',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {},
              child: const Text(
                'Lihat Kalender',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFB57F26),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildStep2ScheduleOptions(),
        const SizedBox(height: 20),

        // Tipe Kamar
        if (_roomOptions.isNotEmpty) ...[
          const Text(
            'Tipe Kamar',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: _roomOptions.map((opt) {
              final isSelected = _selectedRoom == opt['name'] || _selectedRoom == opt['key'];
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _selectedRoom = opt['name'] as String;
                        _roomPrice = (opt['price'] as num).toDouble();
                      });
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFFFFF7EB) : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected ? const Color(0xFFE8B972) : const Color(0xFFE2E8F0),
                          width: isSelected ? 1.5 : 1.0,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            opt['label'] as String,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isSelected ? const Color(0xFF1F1F1F) : const Color(0xFF4A4A4A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            opt['formatted'] as String,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB57F26),
                            ),
                          ),
                          if ((opt['capacity'] as String).isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              opt['capacity'] as String,
                              style: const TextStyle(fontSize: 10, color: Color(0xFF72787D),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
        ] else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Harga Paket', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                        ),
                      ),
                      SizedBox(height: 2),
                      Text('Sesuai program paket', style: TextStyle(fontSize: 11, color: Color(0xFF72787D)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.package.startingPrice != null
                        ? widget.package.formattedPrice
                        : 'Hubungi Kami',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFFB57F26),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        const SizedBox(height: 20),

        // Jumlah Jemaah
        const Text(
          'Jumlah Jemaah',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              // Dewasa
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dewasa',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                          ),
                        ),
                        Text(
                          'Usia 12 tahun ke atas',
                          style: TextStyle(fontSize: 11, color: Color(0xFF72787D),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildCounter(
                    value: _adultCount,
                    minValue: 1,
                    onChanged: (val) => setState(() => _adultCount = val),
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(color: Color(0xFFF1F5F9), height: 1),
              ),
              // Anak
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Anak',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                          ),
                        ),
                        Text(
                          'Usia 2 – 11 tahun',
                          style: TextStyle(fontSize: 11, color: Color(0xFF72787D),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildCounter(
                    value: _childCount,
                    minValue: 0,
                    onChanged: (val) => setState(() => _childCount = val),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Rincian Harga Card
        const Text(
          'Rincian Harga',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Paket ${_selectedRoom != null ? "$_selectedRoom " : ""}× $_totalParticipants jemaah',
                      style: const TextStyle(fontSize: 13, color: Color(0xFF555B60),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Rp ${_formatRupiah(subtotal)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1F1F1F),
                      ),
                    ),
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(color: Color(0xFFF1F5F9), height: 1),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Total Pembayaran',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Rp ${_formatRupiah(subtotal)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF1F1F1F),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        ElevatedButton(
          onPressed: _onScheduleNext,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFECC485),
            foregroundColor: const Color(0xFF1F1F1F),
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100),
            ),
          ),
          child: const Text(
            'Lanjut ke Data Diri',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _buildStep2ScheduleOptions() {
    final groups = widget.package.departureGroups;
    if (groups.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: groups.take(3).map((grp) {
              final isSelected = _selectedGroup?.id == grp.id;
              final isFull = grp.isFull;

              final dateStr = grp.departureDate != null
                  ? '${grp.departureDate!.day} ${_monthName(grp.departureDate!.month)} ${grp.departureDate!.year}'
                  : grp.name;

              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: isFull ? null : () => setState(() => _selectedGroup = grp),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isFull
                            ? const Color(0xFFF1F1F1)
                            : (isSelected ? const Color(0xFFFFF7EB) : Colors.white),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isFull
                              ? const Color(0xFFE0E0E0)
                              : (isSelected ? const Color(0xFFE8B972) : const Color(0xFFE2E8F0)),
                          width: isSelected ? 1.5 : 1.0,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            dateStr,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isFull ? const Color(0xFFA0A6AC) : const Color(0xFF1F1F1F),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isFull
                                ? 'Penuh'
                                : (grp.remainingQuota != null
                                    ? 'Sisa ${grp.remainingQuota} kursi'
                                    : 'Tersedia'),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: isFull ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (_selectedGroup != null &&
              (_selectedGroup!.airlines.isNotEmpty || _selectedGroup!.hotels.isNotEmpty)) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_selectedGroup!.airlines.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const Icon(Icons.flight_takeoff_rounded, size: 16, color: Color(0xFF1E40AF),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _selectedGroup!.airlines.join(', '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF1F1F1F),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _selectedGroup!.airlinesConfirmed
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _selectedGroup!.airlinesConfirmed ? 'Sudah pasti' : 'Rencana (atau setaraf)',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _selectedGroup!.airlinesConfirmed
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_selectedGroup!.hotels.isNotEmpty) const Divider(height: 14),
                  ],
                  if (_selectedGroup!.hotels.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const Icon(Icons.apartment_rounded, size: 16, color: Color(0xFFB57F26),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _selectedGroup!.hotels.map((h) => h.text).join(' · '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF1F1F1F),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _selectedGroup!.hotelsConfirmed
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _selectedGroup!.hotelsConfirmed ? 'Sudah pasti' : 'Rencana (atau setaraf)',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _selectedGroup!.hotelsConfirmed
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    }

    // Jika tanpa grup, sediakan date picker fleksibel
    return InkWell(
      onTap: () async {
        final now = DateTime.now();
        final picked = await showDatePicker(
          context: context,
          initialDate: _preferredDate ?? now.add(const Duration(days: 30)),
          firstDate: now.add(const Duration(days: 1)),
          lastDate: now.add(const Duration(days: 365 * 2)),
        );
        if (picked != null) {
          setState(() => _preferredDate = picked);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            const Icon(Icons.calendar_today_outlined, size: 20, color: Color(0xFF72787D),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Rencana tanggal (dikonfirmasi admin)', style: TextStyle(fontSize: 11, color: Color(0xFF72787D)),
                  ),
                  Text(
                    _preferredDate != null
                        ? '${_preferredDate!.day}/${_preferredDate!.month}/${_preferredDate!.year}'
                        : 'Pilih Tanggal',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, color: Color(0xFF72787D)),
          ],
        ),
      ),
    );
  }

  Widget _buildCounter({
    required int value,
    required int minValue,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: value > minValue ? () => onChanged(value - 1) : null,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: value > minValue ? const Color(0xFFECC485) : const Color(0xFFF1F5F9),
            ),
            child: Icon(Icons.remove, size: 16, color: value > minValue ? const Color(0xFF1F1F1F) : const Color(0xFF94A3B8),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            '$value',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
            ),
          ),
        ),
        GestureDetector(
          onTap: () => onChanged(value + 1),
          child: Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFECC485),
            ),
            child: const Icon(Icons.add, size: 16, color: Color(0xFF1F1F1F)),
          ),
        ),
      ],
    );
  }

  // ---- STEP 3 (KONFIRMASI PEMESANAN) ----
  Widget _buildStep3Pembayaran() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        const Text(
          'Ringkasan Pemesanan',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF1F1F1F),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Permintaan pemesanan akan dikirim ke tim Doa Ibu untuk dikonfirmasi. Pembayaran belum dilakukan pada langkah ini.',
          style: TextStyle(fontSize: 12, height: 1.5, color: Color(0xFF72787D)),
        ),
        const SizedBox(height: 10),
        // UX-10: ringkasan item yang dipesan, bukan hanya total.
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            children: [
              _buildSummaryRow('Paket', widget.package.name),
              const Divider(height: 18, color: Color(0xFFF1F5F9)),
              _buildSummaryRow('Tanggal', _bookingDateLabel),
              const Divider(height: 18, color: Color(0xFFF1F5F9)),
              _buildSummaryRow(
                'Jumlah',
                '$_adultCount dewasa${_childCount > 0 ? ' · $_childCount anak' : ''}',
              ),
              const Divider(height: 18, color: Color(0xFFF1F5F9)),
              _buildSummaryRow('Tipe Kamar', _selectedRoom ?? 'Sesuai paket'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFFECC485),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Rp ${_formatRupiah(_payableAmount)}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1F1F1F),
                ),
              ),
              const SizedBox(height: 14),
              // Simpan pilihan pembayaran pada permintaan; belum menagih.
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _isDpSelected = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: _isDpSelected ? Colors.white : Colors.transparent,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Bayar DP · Rp ${_formatRupiah(_dpPerPerson * _totalParticipants)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _isDpSelected ? const Color(0xFF1F1F1F) : const Color(0xFF4A3B22),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _isDpSelected = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: !_isDpSelected ? Colors.white : Colors.transparent,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Bayar Lunas',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: !_isDpSelected ? const Color(0xFF1F1F1F) : const Color(0xFF4A3B22),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF7EB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE8B972)),
          ),
          child: const Text(
            'Setelah admin mengonfirmasi pesanan, rincian pembayaran (transfer manual atau QRIS) akan muncul di detail pesanan. Anda belum membayar apa pun pada tahap ini.',
          style: TextStyle(fontSize: 12,
              height: 1.5, color: Color(0xFF4A3B22),
        ),
          ),
        ),
        const SizedBox(height: 16),

        // UX-09: persetujuan Syarat & Ketentuan ringkas sebelum mengirim.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                key: const Key('booking-terms-checkbox'),
                value: _termsAccepted,
                activeColor: const Color(0xFFB57F26),
                onChanged: (v) => setState(() => _termsAccepted = v ?? false),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Saya menyetujui ', style: TextStyle(fontSize: 12, color: Color(0xFF4A4A4A))),
                    InkWell(
                      onTap: _showTerms,
                      child: const Text(
                        'Syarat & Ketentuan',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB57F26),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                    const Text(' pemesanan Travel Doa Ibu.', style: TextStyle(fontSize: 12, color: Color(0xFF4A4A4A))),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_inlineError != null) ...[
          const SizedBox(height: 8),
          Text(_inlineError!, style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
        ],
        const SizedBox(height: 20),

        // Bottom Action Buttons
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Batalkan Pesanan?'),
                      content: const Text('Data pemesanan yang telah diisi tidak akan disimpan.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Lanjut Pesan'),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.pop(context); // Dialog
                            Navigator.pop(context); // Form
                          },
                          child: const Text('Ya, Batalkan', style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ],
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1F1F1F),
                  side: const BorderSide(color: Color(0xFFECC485)),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100),
                  ),
                ),
                child: const Text('Batalkan', style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ElevatedButton(
                onPressed: (_isSubmitting || !_termsAccepted) ? null : _submitBooking,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFECC485),
                  foregroundColor: const Color(0xFF1F1F1F),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100),
                  ),
                ),
                child: _isSubmitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF1F1F1F),
                        ),
                    )
                  : const Text(
                        'Kirim Permintaan', style: TextStyle(fontWeight: FontWeight.w800),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String get _bookingDateLabel {
    final date = _selectedGroup?.departureDate ?? _preferredDate;
    if (date == null) return 'Belum dipilih';
    return '${date.day} ${_monthName(date.month)} ${date.year}';
  }

  Widget _buildSummaryRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF72787D))),
        ),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1F1F1F)),
          ),
        ),
      ],
    );
  }

  void _showTerms() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Syarat & Ketentuan Pemesanan'),
        content: const SingleChildScrollView(
          child: Text(
            '1. Mengirim permintaan pemesanan belum berarti Anda membayar; admin akan mengonfirmasi ketersediaan kuota dan harga akhir.\n'
            '2. Data jemaah (nama, NIK, tanggal lahir, paspor) harus benar dan sesuai dokumen resmi.\n'
            '3. Pembayaran dilakukan setelah pesanan dikonfirmasi, melalui transfer manual atau QRIS yang tercantum di detail pesanan.\n'
            '4. Pembatalan mengikuti ketentuan yang berlaku dan dapat dilihat di detail pesanan.\n'
            '5. Dengan mencentang persetujuan, Anda setuju data dipakai untuk pemrosesan perjalanan sesuai kebijakan privasi.',
            style: TextStyle(fontSize: 12.5, height: 1.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup')),
        ],
      ),
    );
  }

  Widget _buildInputField({
    required String label,
    required String hint,
    required IconData icon,
    required TextEditingController controller,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: Color(0xFF1F1F1F),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 14, color: Color(0xFF1F1F1F)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
            prefixIcon: Icon(icon, color: const Color(0xFF72787D), size: 20),
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0xFFE8B972), width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _formatPriceCompact(double amount) {
    if (amount >= 1000000) {
      final jt = amount / 1000000;
      if (jt == jt.roundToDouble()) {
        return '${jt.toInt()} jt';
      } else {
        return '${jt.toStringAsFixed(1).replaceAll('.', ',')} jt';
      }
    }
    return _formatRupiah(amount);
  }

  String _formatRupiah(double amount) {
    final intVal = amount.toInt();
    final str = intVal.toString();
    final buffer = StringBuffer();
    int count = 0;
    for (int i = str.length - 1; i >= 0; i--) {
      buffer.write(str[i]);
      count++;
      if (count % 3 == 0 && i > 0) {
        buffer.write('.');
      }
    }
    return buffer.toString().split('').reversed.join('');
  }

  String _monthName(int month) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    return (month >= 1 && month <= 12) ? months[month - 1] : '';
  }
}
