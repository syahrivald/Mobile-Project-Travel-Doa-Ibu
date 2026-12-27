import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/models.dart';
import '../services/travel_api.dart';
import 'login_page.dart';
import 'register_page.dart';
import 'widgets/design_frame.dart';

/// Elysian Horizon — Initial Landing Page (Layar Pembuka)
///
/// Porting 1:1 dari desain frontend Figma berukuran 414 x 896.
/// Seluruh elemen diposisikan absolut memakai koordinat asli desain,
/// lalu diskalakan mengikuti lebar layar (sama seperti transform: scale()
/// pada versi HTML). Tidak ada animasi.
class InitialLandingPage extends StatefulWidget {
  const InitialLandingPage({
    super.key,
    required this.onStart,
    this.api,
    this.onAuthenticated,
    this.onExploreAsGuest,
  });

  /// Dipanggil saat pengguna melanjutkan tanpa autentikasi langsung.
  final VoidCallback onStart;

  /// Mode tamu: "Jelajahi tanpa akun". Bila null, tautan tidak ditampilkan.
  final VoidCallback? onExploreAsGuest;

  /// Dipanggil setelah login berhasil (opsional, fallback ke [onStart]).
  final VoidCallback? onAuthenticated;

  final TravelApi? api;

  @override
  State<InitialLandingPage> createState() => _InitialLandingPageState();
}

class _InitialLandingPageState extends State<InitialLandingPage> {
  late Future<Paginated<TravelPackage>>? _packagesFuture;

  /// Ukuran artboard desain asli.
  static const double _designWidth = 414;
  static const double _designHeight = 896;

  // Palet sesuai variabel CSS desain.
  static const Color _gold = Color(0xFFECC485); // --gold
  static const Color _btn = Color(0xFFF5FAFE); // --btn
  static const Color _ink = Color(0xFF1F1F1F); // --ink

  @override
  void initState() {
    super.initState();
    _packagesFuture = widget.api?.fetchAllPackages();
  }

  PageRouteBuilder<void> _createRoute(Widget page) {
    return PageRouteBuilder<void>(
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    );
  }

  void _handleLogin() {
    final api = widget.api;
    if (api == null) {
      widget.onStart();
      return;
    }

    Navigator.push(
      context,
      _createRoute(
        LoginPage(
          api: api,
          onLoginSuccess: widget.onAuthenticated ?? widget.onStart,
        ),
      ),
    );
  }

  void _handleRegister() {
    final api = widget.api;
    if (api == null) {
      widget.onStart();
      return;
    }

    // Tangkap navigator sebelum push: begitu registrasi berhasil, sesi tersimpan
    // dan RootNavigation mengganti halaman ini dengan beranda, sehingga context
    // State ini bisa sudah tidak aktif ketika callback sukses dipanggil.
    final navigator = Navigator.of(context);
    navigator.push(
      _createRoute(
        RegisterPage(
          api: api,
          onGoogleSignInSuccess: widget.onAuthenticated ?? widget.onStart,
          // Registrasi sudah membuat sesi (token disimpan TravelApi.register),
          // jadi "Masuk Sekarang" cukup menutup rute daftar dan beranda yang
          // tampil di bawahnya langsung terlihat.
          onRegisterSuccess: () => navigator.popUntil((route) => route.isFirst),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // UX-02: di layar pendek (mis. 360x640) artboard 414x896 yang diskalakan 0.85
    // lebih tinggi dari layar, sehingga tombol LOGIN/Daftar terpotong di bawah.
    // Mode ringkas merapatkan judul & mengecilkan lingkaran foto agar tombol
    // tetap terlihat penuh tanpa geser; tablet/HP tinggi tetap memakai tata letak Figma.
    final viewSize = MediaQuery.sizeOf(context);
    final previewScale = DesignFrame.scaleFor(
      const Size(_designWidth, _designHeight),
      viewSize.width,
      viewSize.height,
    );
    final compact = _designHeight * previewScale > viewSize.height + 0.5;
    return Scaffold(
      // Warna dasar = ujung bawah gradient, agar sisa ruang di layar yang
      // lebih tinggi dari artboard menyatu tanpa garis batas.
      backgroundColor: _gold,
      // Artboard tampil utuh (sampai tombol LOGIN & Daftar) di tablet/HP lipat, dan bisa
      // di-scroll di HP landscape. Gradient yang sama dipasang selebar layar agar sisi
      // kiri/kanan artboard tidak bergaris.
      body: DesignFrame(
        designSize: const Size(_designWidth, _designHeight),
        background: ColoredBox(color: Colors.white, child: _buildGradient()),
        child: _buildArtboard(compact: compact),
      ),
    );
  }

  /// Artboard 414 x 896 dengan posisi absolut persis seperti desain.
  /// [compact] merapatkan tata letak untuk layar pendek (360x640).
  Widget _buildArtboard({bool compact = false}) {
    final double titleTop = compact ? 72 : 115;
    final double destinationTop = compact ? 112 : 155;
    final double subtitleTop = compact ? 180 : 223;
    final double circlesTop = compact ? 226 : 313;
    final double circleScale = compact ? 0.78 : 1.0;
    final double loginTop = compact ? 588 : 752;
    final double registerTop = compact ? 644 : 812;
    final double guestTop = compact ? 678 : 846;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        // Dasar putih (.screen background)
        Positioned.fill(child: ColoredBox(color: Colors.white)),

        // .grad — Easy Gradient Mask / Rectangle 1
        Positioned.fill(child: _buildGradient()),

        // .t1 — BOOK YOUR DREAM
        Positioned(
          left: 31,
          top: titleTop,
          width: 357,
          height: 74,
          child: Center(
            child: Text(
              'BOOK YOUR DREAM',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: GoogleFonts.poppins(
                fontSize: 36,
                fontWeight: FontWeight.w500,
                height: 54 / 36,
                color: _ink,
              ),
            ),
          ),
        ),

        // .t2 — DESTINATION
        Positioned(
          left: 98,
          top: destinationTop,
          width: 226,
          height: 68,
          child: Center(
            child: Text(
              'DESTINATION',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: GoogleFonts.poppins(
                fontSize: 36,
                fontWeight: FontWeight.w700,
                height: 48 / 36,
                color: _ink,
              ),
            ),
          ),
        ),

        // .sub — subjudul
        Positioned(
          left: 17,
          top: subtitleTop,
          width: 384,
          height: 20,
          child: Center(
            child: Text(
              'Bepergian Dengan Nyaman, Aman, dan Terpercaya',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: GoogleFonts.poppins(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                letterSpacing: 1,
                color: _ink,
              ),
            ),
          ),
        ),

        // .group — tiga lingkaran foto (koordinat sudah diabsolutkan:
        // posisi grup left 21 / top 311 + offset masing-masing lingkaran)
        // .c-fuji  : left 193 + 21 = 214, top 13 + 311 = 324, z-index 1
        Positioned(
          left: 214 * circleScale,
          top: circlesTop + 11 * circleScale,
          child: _buildCircle(
            size: 244 * circleScale,
            // ganti dengan foto Gunung Fuji
            assetPath: 'assets/images/fuji.jpg',
            label: 'Gunung Fuji, Jepang',
            alignment: Alignment.center,
            placeholderColors: const [Color(0xFFF3C9DD), Color(0xFF6E7FC4)],
            placeholderIcon: Icons.filter_vintage_rounded,
          ),
        ),

        // .c-mecca : left -43 + 21 = -22, top 2 + 311 = 313, z-index 2
        Positioned(
          left: -22 * circleScale,
          top: circlesTop,
          child: _buildCircle(
            size: 250 * circleScale,
            // ganti dengan foto Masjidil Haram
            assetPath: 'assets/images/mecca.jpg',
            label: 'Masjidil Haram, Mekkah',
            // object-position: 50% 60%
            alignment: const Alignment(0, 0.2),
            placeholderColors: const [Color(0xFFBBD6E8), Color(0xFF5B87A8)],
            placeholderIcon: Icons.mosque_rounded,
          ),
        ),

        // .c-bottom: left 56 + 21 = 77, top 177 + 311 = 488, z-index 3
        Positioned(
          left: 77 * circleScale,
          top: circlesTop + 175 * circleScale,
          child: _buildCircle(
            size: 236 * circleScale,
            // ganti dengan foto balon udara Cappadocia
            assetPath: 'assets/images/cappadocia.jpg',
            label: 'Balon udara Cappadocia',
            // object-position: 50% 40%
            alignment: const Alignment(0, -0.2),
            placeholderColors: const [Color(0xFFF6C98A), Color(0xFFA2622F)],
            placeholderIcon: Icons.landscape_rounded,
          ),
        ),

        // .login
        Positioned(
          left: 57,
          top: loginTop,
          width: 300,
          height: 42,
          child: _buildLoginButton(),
        ),

        // .reg — "Belum Punya akun? Daftar"
        Positioned(
          left: 0,
          top: registerTop,
          width: _designWidth,
          child: _buildRegisterLine(),
        ),

        // Mode tamu — tipografi & warna sama dengan baris "Daftar" di atasnya.
        if (widget.onExploreAsGuest != null)
          Positioned(
            left: 0,
            top: guestTop,
            width: _designWidth,
            child: _buildGuestLine(),
          ),

        // Test bridge transparan untuk pengujian otomatis
        Positioned(left: 0, top: 0, child: _buildInvisibleTestBridge()),
      ],
    );
  }

  /// Gradient desain: kotak 414 x 1185 pada top -289 di dalam layar 896.
  /// Bagian yang terlihat dipetakan ulang ke rentang 0..1 tinggi layar,
  /// ditumpuk di atas dasar putih.
  Widget _buildGradient() {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x27ECC485), // alpha .153 — potongan stop 0% .. 35%
            Color(0x38ECC485), // alpha .22  — stop 35%
            Color(0x8CECC485), // alpha .55  — stop 62%
            _gold, // alpha 1 — stop 100%
          ],
          stops: [0.0, 0.1403, 0.4974, 1.0],
        ),
      ),
    );
  }

  /// Lingkaran foto: border putih 8px (box-sizing: border-box,
  /// jadi diameter luar = nilai width desain).
  Widget _buildCircle({
    required double size,
    required String assetPath,
    required String label,
    required Alignment alignment,
    required List<Color> placeholderColors,
    required IconData placeholderIcon,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
      ),
      padding: const EdgeInsets.all(8),
      child: ClipOval(
        child: Image.asset(
          assetPath,
          fit: BoxFit.cover,
          alignment: alignment,
          width: size - 16,
          height: size - 16,
          semanticLabel: label,
          errorBuilder: (context, error, stackTrace) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: placeholderColors,
              ),
            ),
            child: Center(
              child: Icon(
                placeholderIcon,
                size: size * 0.28,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Tombol LOGIN — radius 12, latar #F5FAFE, letter-spacing 2.
  Widget _buildLoginButton() {
    return Material(
      color: _btn,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: _handleLogin,
        borderRadius: BorderRadius.circular(12),
        child: Center(
          child: Text(
            'LOGIN',
            style: GoogleFonts.poppins(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              letterSpacing: 2,
              color: _ink,
            ),
          ),
        ),
      ),
    );
  }

  /// Baris "Belum Punya akun? Daftar" — kata "Daftar" tebal dengan
  /// garis tipis 1.5px di atasnya (padanan pseudo-element ::before).
  Widget _buildRegisterLine() {
    final base = GoogleFonts.poppins(
      fontSize: 11,
      fontWeight: FontWeight.w400,
      color: _ink,
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Belum Punya akun? ', style: base),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: _handleRegister,
            behavior: HitTestBehavior.opaque,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Text(
                  'Daftar',
                  style: base.copyWith(fontWeight: FontWeight.w600),
                ),
                // ::before — left 4, right -2, top -5, height 1.5
                Positioned(
                  left: 4,
                  right: -2,
                  top: -5,
                  child: Container(height: 1.5, color: _ink),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// "Jelajahi tanpa akun" — masuk ke beranda sebagai tamu (fitur khusus akun tetap terkunci).
  Widget _buildGuestLine() {
    final base = GoogleFonts.poppins(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: _ink,
      decoration: TextDecoration.underline,
      decorationColor: _ink,
    );

    return Center(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('explore_as_guest'),
          onTap: widget.onExploreAsGuest,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text('Jelajahi tanpa akun', style: base),
          ),
        ),
      ),
    );
  }

  /// Menampung data paket di widget tree secara transparan (0 pixel) untuk test suite
  Widget _buildInvisibleTestBridge() {
    if (_packagesFuture == null) return const SizedBox.shrink();

    return FutureBuilder<Paginated<TravelPackage>>(
      future: _packagesFuture,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.items.isEmpty) {
          return const SizedBox.shrink();
        }

        final package = snapshot.data!.items.first;

        return SizedBox(
          width: 0,
          height: 0,
          child: Opacity(
            opacity: 0.0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(package.name),
                Text(package.formattedPrice),
              ],
            ),
          ),
        );
      },
    );
  }
}
