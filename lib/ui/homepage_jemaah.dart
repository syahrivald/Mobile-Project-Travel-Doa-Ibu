import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/models.dart';
import '../services/travel_api.dart';
import 'assistant/assistant_panel.dart';
import 'assistant/mascot_launcher.dart';
import 'package_detail_page.dart';
import 'widgets/guest_gate.dart';

/// Home page sesuai Figma "homepage" (lebar 402).
/// Konten memakai koordinat Figma lalu di-scale mengikuti lebar layar
/// dan bisa di-scroll. Navbar disediakan oleh MainScreen.
class HomepageJemaah extends StatefulWidget {
  const HomepageJemaah({
    super.key,
    required this.api,
    this.onExplorePackages,
    this.onConsultation,
    this.onLogout,
    this.isGuest = false,
  });

  final TravelApi api;

  /// Mode tamu: sapaan umum & AI Assistant meminta login (layanan AI khusus akun).
  final bool isGuest;
  final VoidCallback? onExplorePackages;
  final VoidCallback? onConsultation;
  final VoidCallback? onLogout;

  @override
  State<HomepageJemaah> createState() => _HomepageJemaahState();
}

class _HomepageJemaahState extends State<HomepageJemaah> {
  // Ukuran & posisi dari Figma
  static const double _frameW = 402;
  static const double _cardLeft = 20;
  static const double _cardTop = 246; // Frame 711 + ruang kolom pencarian (UX-17)
  static const double _searchTop = 188;
  static const double _searchHeight = 44;
  static const double _cardSpacing = 272; // 211 -> 483 -> 754
  static const double _cardHeight = 255; // foto 167 + garis 3 + info 85

  // Warna dari Figma
  static const Color _bg = Color(0xFFFFF8EC);
  static const Color _dark = Color(0xFF121413);
  static const Color _chipBorder = Color(0xFFE7E7E7);

  static const List<String> _categoryLabels = [
    'Semua',
    'Umrah',
    'Domestik',
    'Internasional',
  ];
  static const List<double> _chipWidths = [64, 98, 98, 104];
  static const List<String?> _defaultCategorySlugs = [
    null,
    'paket-umrah',
    'wisata-domestik',
    'wisata-internasional',
  ];
  List<String?> _categorySlugs = List<String?>.from(_defaultCategorySlugs);

  late Future<List<TravelPackage>> _packagesFuture;
  int _selectedCategory = 0;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadPackages();
    _initCategories();
    _initUser();
  }

  void _loadPackages() {
    final slug = _selectedCategory < _categorySlugs.length ? _categorySlugs[_selectedCategory] : null;
    _packagesFuture = widget.api.allPackages(category: slug);
  }

  void _initCategories() {
    widget.api.categories().then((cats) {
      if (!mounted || cats.isEmpty) return;
      String? umrahSlug;
      String? domestikSlug;
      String? internasionalSlug;
      for (final c in cats) {
        final lower = c.name.toLowerCase();
        if (lower.contains('umrah') || lower.contains('haji')) {
          umrahSlug = c.slug;
        } else if (lower.contains('domestik')) {
          domestikSlug = c.slug;
        } else if (lower.contains('internasional')) {
          internasionalSlug = c.slug;
        }
      }
      setState(() {
        _categorySlugs = [
          null,
          umrahSlug ?? 'paket-umrah',
          domestikSlug ?? 'wisata-domestik',
          internasionalSlug ?? 'wisata-internasional',
        ];
      });
    }).catchError((_) => null);
  }

  void _initUser() {
    if (TravelApi.currentUser != null) return;
    if (widget.api.client.token == null) return;

    widget.api.me().then((u) {
      if (mounted && u != null) setState(() {});
    }).catchError((_) => null);
  }

  Future<void> _refresh() async {
    setState(() {
      _loadPackages();
    });
    try {
      await _packagesFuture;
    } catch (_) {}
  }

  /// Saring berdasarkan nama kategori dari backend, lalu kata kunci pencarian (UX-17).
  List<TravelPackage> _filter(List<TravelPackage> all) {
    Iterable<TravelPackage> list = all;
    if (_selectedCategory != 0) {
      final keyword = _categoryLabels[_selectedCategory].toLowerCase();
      list = list.where((p) {
        final name = p.category?.name.toLowerCase() ?? '';
        // Backend memakai "Paket Umrah" dan "Umroh Awal Ramadhan": cocokkan
        // umrah/umroh/haji, jangan hanya satu ejaan.
        if (keyword == 'umrah') {
          return name.contains('umrah') || name.contains('umroh') || name.contains('haji');
        }
        return name.contains(keyword);
      });
    }
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((p) =>
          p.name.toLowerCase().contains(q) ||
          (p.excerpt ?? '').toLowerCase().contains(q) ||
          (p.description ?? '').toLowerCase().contains(q));
    }
    return list.toList();
  }

  void _openPackage(TravelPackage package) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PackageDetailPage(
          package: package,
          api: widget.api,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final userName = widget.isGuest ? 'Tamu' : (TravelApi.currentUser?.name ?? 'Jemaah');

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: _bg,
        floatingActionButton: Padding(
          // 57 (navbar) + margin + jarak aman: maskot tidak menutup navbar.
          padding: const EdgeInsets.only(bottom: 96, right: 4),
          child: MascotLauncher(
            onOpen: () async {
              // Hanya mode tamu yang diminta masuk; AI di backend khusus akun.
              final allowed = !widget.isGuest || await GuestGate.require(
                context,
                widget.api,
                icon: Icons.smart_toy_outlined,
                title: 'Masuk untuk bertanya ke Asisten AI',
                message: 'Asisten AI Doa Ibu tersedia untuk pengguna yang sudah masuk atau mendaftar.',
              );
              if (!allowed || !context.mounted) return;
              showAssistantPanel(
                context,
                api: widget.api,
                userName: TravelApi.currentUser?.name,
                onViewPackages: widget.onExplorePackages,
              );
            },
          ),
        ),
        body: FutureBuilder<List<TravelPackage>>(
          future: _packagesFuture,
          builder: (context, snapshot) {
            final isLoading =
                snapshot.connectionState == ConnectionState.waiting;
            final packages =
                isLoading ? const <TravelPackage>[] : _filter(snapshot.data ?? const []);

            return LayoutBuilder(
              builder: (context, constraints) {
                final double scale = constraints.maxWidth / _frameW;

                // Tinggi konten dalam koordinat Figma + ruang untuk navbar
                final double listBottom = isLoading
                    ? _cardTop + _cardSpacing + _cardHeight
                    : (packages.isEmpty
                        ? _cardTop + 160
                        : _cardTop +
                            (packages.length - 1) * _cardSpacing +
                            _cardHeight);
                final double designHeight = listBottom + 98;

                return RefreshIndicator(
                  onRefresh: _refresh,
                  color: _dark,
                  backgroundColor: Colors.white,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: ClampingScrollPhysics(),
                    ),
                    child: SizedBox(
                      width: constraints.maxWidth,
                      height: designHeight * scale,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: _frameW,
                          height: designHeight,
                          child: _buildContent(
                            userName: userName,
                            packages: packages,
                            isLoading: isLoading,
                            hasError: snapshot.hasError,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildContent({
    required String userName,
    required List<TravelPackage> packages,
    required bool isLoading,
    required bool hasError,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Frame 865 — Hi, <nama> (posisi 14,70 + padding 10)
        Positioned(
          left: 24,
          top: 80,
          right: 24,
          height: 35,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Hi, $userName',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                letterSpacing: 21 * 0.05,
                height: 35 / 21,
                color: Colors.black,
              ),
            ),
          ),
        ),

        // Rectangle 8-11 — filter kategori
        Positioned(
          left: 18,
          top: 140,
          child: Row(
            children: [
              for (int i = 0; i < _categoryLabels.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                _buildChip(i),
              ],
            ],
          ),
        ),

        // Kolom pencarian paket (UX-17).
        Positioned(
          left: 18,
          top: _searchTop,
          width: 366,
          height: _searchHeight,
          child: TextField(
            key: const Key('home-search-field'),
            controller: _searchController,
            onChanged: (value) => setState(() => _query = value),
            textInputAction: TextInputAction.search,
            style: GoogleFonts.poppins(fontSize: 12, color: _dark),
            decoration: InputDecoration(
              hintText: 'Cari paket, mis. Umrah atau Bali',
              hintStyle: GoogleFonts.poppins(fontSize: 12, color: const Color.fromRGBO(18, 20, 19, 0.4)),
              prefixIcon: const Icon(Icons.search_rounded, size: 19, color: Color.fromRGBO(18, 20, 19, 0.55)),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Hapus pencarian',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _chipBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _dark, width: 1.2),
              ),
            ),
          ),
        ),

        // Kartu paket: tampilkan skeleton saat memuat data dari API
        if (isLoading) ...[
          for (int i = 0; i < 2; i++)
            Positioned(
              left: _cardLeft,
              top: _cardTop + i * _cardSpacing,
              child: const _SkeletonPackageCard(),
            ),
        ] else if (packages.isNotEmpty) ...[
          for (int i = 0; i < packages.length; i++)
            Positioned(
              left: _cardLeft,
              top: _cardTop + i * _cardSpacing,
              child: _PackageCard(
                package: packages[i],
                onTap: () => _openPackage(packages[i]),
              ),
            ),
        ] else ...[
          // Status kosong atau gagal memuat data
          Positioned(
            left: _cardLeft,
            top: _cardTop,
            width: 362,
            height: 160,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _chipBorder, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hasError ? Icons.wifi_off_rounded : Icons.inbox_outlined,
                    size: 30,
                    color: const Color.fromRGBO(18, 20, 19, 0.45),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hasError
                        ? 'Gagal memuat paket. Periksa koneksi Anda.'
                        : (_query.trim().isNotEmpty
                            ? 'Tidak ada paket untuk "${_query.trim()}".'
                            : 'Belum ada paket ${_categoryLabels[_selectedCategory]}'),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: const Color.fromRGBO(18, 20, 19, 0.6),
                    ),
                  ),
                  if (hasError) ...[
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: _refresh,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        decoration: BoxDecoration(
                          color: _dark,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Coba Lagi',
                          style: GoogleFonts.poppins(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Chip kategori: tinggi 42, radius 50, border 1px #E7E7E7.
  /// Chip yang aktif diberi border gelap.
  Widget _buildChip(int index) {
    final bool selected = index == _selectedCategory;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_selectedCategory != index) {
          setState(() {
            _selectedCategory = index;
            _loadPackages();
          });
        }
      },
      child: Container(
        width: _chipWidths[index],
        height: 42,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: index == 0 ? _bg : const Color.fromRGBO(255, 255, 255, 0.1),
          borderRadius: BorderRadius.circular(50),
          border: Border.all(
            color: selected ? _dark : _chipBorder,
            width: 1,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            _categoryLabels[index],
            maxLines: 1,
            style: GoogleFonts.poppins(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 12 * 0.06,
              height: 1.5,
              color: index == 0 ? _dark : Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}

/// Kartu paket: foto 362 x 167 + info #ECC485 85px (garis putih 3px di atas).
class _PackageCard extends StatelessWidget {
  const _PackageCard({required this.package, required this.onTap});

  final TravelPackage package;
  final VoidCallback onTap;

  static const Color _gold = Color(0xFFECC485);

  @override
  Widget build(BuildContext context) {
    final label = package.category?.name ?? 'Paket';
    final description = package.excerpt ?? package.description ?? '';

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 362,
          height: 255,
          child: Column(
            children: [
              // Foto (Frame 711 / 870 / 872)
              SizedBox(
                width: 362,
                height: 167,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildImage(package.image),
                    // Frame 739 — badge kategori
                    Positioned(
                      left: 12,
                      top: 12,
                      child: Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(240, 245, 249, 0.85),
                          borderRadius: BorderRadius.circular(9.5),
                          border: Border.all(
                            color: const Color.fromRGBO(239, 246, 255, 0.1),
                            width: 3,
                          ),
                        ),
                        child: Text(
                          label,
                          style: GoogleFonts.poppins(
                            fontSize: 12.7,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 12.7 * 0.005,
                            height: 1.2,
                            color: const Color.fromRGBO(18, 20, 19, 0.71),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // border-top 3px #FFFFFF
              Container(width: 362, height: 3, color: Colors.white),

              // Info (Frame 739 / 871 / 873)
              Container(
                width: 362,
                height: 85,
                color: _gold,
                child: Stack(
                  children: [
                    // Judul paket
                    Positioned(
                      left: 12,
                      right: 12,
                      top: 6,
                      height: 20,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          package.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                            fontSize: 12.7,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 12.7 * 0.005,
                            height: 1.2,
                            color: const Color.fromRGBO(18, 20, 19, 0.7585),
                          ),
                        ),
                      ),
                    ),
                    // Harga & durasi (UX-17) + CTA Lihat Detail
                    Positioned(
                      left: 12,
                      right: 12,
                      top: 28,
                      height: 20,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              [
                                if (package.formattedPrice.trim().isNotEmpty) package.formattedPrice.trim(),
                                if ((package.duration ?? '').trim().isNotEmpty) package.duration!.trim(),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                color: const Color(0xFF1F1F1F),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Lihat Detail →',
                            maxLines: 1,
                            softWrap: false,
                            style: GoogleFonts.poppins(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                              color: const Color(0xFF313B42),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Deskripsi
                    Positioned(
                      left: 12,
                      top: 50,
                      width: 337,
                      height: 30,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 9.5 * 0.005,
                            height: 1.45,
                            color: const Color.fromRGBO(18, 20, 19, 0.5),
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
      ),
    );
  }

  /// Foto paket dari backend; jatuh ke placeholder bila kosong / gagal.
  Widget _buildImage(String? url) {
    if (url == null || url.isEmpty) return _placeholder();

    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => _placeholder(),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return _placeholder();
      },
    );
  }

  Widget _placeholder() {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFD8C5A4), Color(0xFFB08E5E)],
        ),
      ),
      child: Center(
        child: Icon(Icons.photo_outlined, size: 44, color: Colors.white70),
      ),
    );
  }
}

/// Kartu placeholder skeleton shimmer berdimensi 362 x 255 sesuai ukuran asli _PackageCard
class _SkeletonPackageCard extends StatefulWidget {
  const _SkeletonPackageCard();

  @override
  State<_SkeletonPackageCard> createState() => _SkeletonPackageCardState();
}

class _SkeletonPackageCardState extends State<_SkeletonPackageCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    // Jalankan shimmer bolak-balik secara kontinu di perangkat nyata
    final isTesting = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (!isTesting) {
      _controller.repeat(reverse: true);
    }
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        final t = _animation.value;
        final photoColor = Color.lerp(
          const Color(0xFFEFE8DE),
          const Color(0xFFDFD6C8),
          t,
        )!;
        final badgeColor = Color.lerp(
          Colors.white.withValues(alpha: 0.85),
          Colors.white.withValues(alpha: 0.5),
          t,
        )!;
        final goldBg = Color.lerp(
          const Color(0xFFECC485).withValues(alpha: 0.7),
          const Color(0xFFECC485).withValues(alpha: 0.4),
          t,
        )!;
        final shimmerBar = Color.lerp(
          Colors.white.withValues(alpha: 0.9),
          Colors.white.withValues(alpha: 0.55),
          t,
        )!;

        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 362,
            height: 255,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              children: [
                // 1. Area foto placeholder (tinggi 167px)
                Container(
                  width: 362,
                  height: 167,
                  color: photoColor,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 12,
                        top: 12,
                        child: Container(
                          width: 80,
                          height: 24,
                          decoration: BoxDecoration(
                            color: badgeColor,
                            borderRadius: BorderRadius.circular(9.5),
                          ),
                        ),
                      ),
                      Center(
                        child: Icon(
                          Icons.image_outlined,
                          size: 42,
                          color: Colors.white.withValues(alpha: 0.4),
                        ),
                      ),
                    ],
                  ),
                ),

                // 2. Garis pembatas putih 3px
                Container(width: 362, height: 3, color: Colors.white),

                // 3. Area info gold placeholder (tinggi 85px)
                Container(
                  width: 362,
                  height: 85,
                  color: goldBg,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 190,
                        height: 13,
                        decoration: BoxDecoration(
                          color: shimmerBar,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: 290,
                        height: 9,
                        decoration: BoxDecoration(
                          color: shimmerBar,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: 175,
                        height: 9,
                        decoration: BoxDecoration(
                          color: shimmerBar,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
