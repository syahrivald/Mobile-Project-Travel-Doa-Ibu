import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/api_config.dart';
import 'core/app_colors.dart';
import 'core/app_theme.dart';
import 'core/breakpoints.dart';
import 'core/guest_session.dart';
import 'core/storage/app_storage.dart';
import 'models/models.dart';
import 'services/travel_api.dart';
import 'ui/admin_shell_page.dart';
import 'ui/contact_page.dart';
import 'ui/homepage_jemaah.dart';
import 'ui/initial_landing_page.dart';
import 'ui/maps_page.dart';
import 'ui/muthawwif_shell_page.dart';
import 'ui/package_detail_page.dart';
import 'ui/profile_page.dart';
import 'ui/ticket_page.dart';
import 'ui/widgets/floating_nav_metrics.dart';
import 'ui/widgets/guest_gate.dart';
import 'ui/widgets/responsive_shell.dart';
import 'ui/widgets/skeleton_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Muat token & profil yang tersimpan sebelum widget pertama dibangun, agar
  // sesi langsung dipulihkan setelah proses aplikasi dibunuh OS.
  try {
    await AppStorage.instance.init();
  } catch (_) {
    // Penyimpanan lokal gagal dimuat: aplikasi tetap bisa dibuka dan login.
  }
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.api});

  final TravelApi? api;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final TravelApi _api;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? TravelApi();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Travel Doa Ibu',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      // UX-09: date picker & label bawaan Material mengikuti bahasa Indonesia.
      locale: const Locale('id'),
      supportedLocales: const [Locale('id'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Tata letak tetap rapi di HP, HP lipat, tablet, dan saat layar diputar.
      builder: ResponsiveShell.builder,
      home: RootNavigation(api: _api),
    );
  }
}

class RootNavigation extends StatefulWidget {
  const RootNavigation({
    super.key,
    required this.api,
    this.initialIndex = 0,
    this.initialTicketId,
  });

  final TravelApi api;

  /// Tab awal untuk jemaah (mis. Tiket setelah selesai memesan).
  final int initialIndex;
  final String? initialTicketId;

  @override
  State<RootNavigation> createState() => _RootNavigationState();
}

class _RootNavigationState extends State<RootNavigation> {
  bool _isRestoringSession = false;

  /// Mode tamu: menjelajah tanpa akun (fitur khusus akun dikunci di MainScreen).
  late bool _isGuest;

  @override
  void initState() {
    super.initState();
    TravelApi.userNotifier.addListener(_onUserChanged);
    TravelApi.sessionExpiredTick.addListener(_onSessionExpired);

    final hasToken = widget.api.client.token != null && widget.api.client.token!.isNotEmpty;
    _isGuest = !hasToken && GuestSession.isActive;
    if (hasToken) {
      if (widget.api.user == null) {
        _isRestoringSession = true;
        widget.api.me().then((user) {
          if (mounted) {
            setState(() {
              _isRestoringSession = false;
            });
          }
        }).catchError((_) {
          if (mounted) {
            setState(() {
              _isRestoringSession = false;
            });
          }
        });
      } else {
        widget.api.me().catchError((_) => null);
      }
    }
  }

  void _onUserChanged() {
    if (mounted) {
      setState(() {
        if (TravelApi.currentUser != null) {
          // Tamu yang baru login/daftar keluar dari mode tamu.
          _isGuest = false;
          GuestSession.exit();
        }
      });
    }
  }

  /// Server menolak sesi (token dicabut/kedaluwarsa, akun dinonaktifkan): tutup
  /// semua halaman yang masih terbuka lalu kembali ke layar awal.
  void _onSessionExpired() {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isRestoringSession = false;
      _isGuest = false;
      _hasEnteredApp = false;
    });
    navigator.popUntil((route) => route.isFirst);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(TravelApi.sessionExpiredMessage)),
      );
  }

  void _enterGuestMode() {
    GuestSession.enter();
    setState(() {
      _isGuest = true;
    });
  }

  void _backToWelcome() {
    GuestSession.exit();
    setState(() {
      _isGuest = false;
    });
  }

  @override
  void dispose() {
    TravelApi.userNotifier.removeListener(_onUserChanged);
    TravelApi.sessionExpiredTick.removeListener(_onSessionExpired);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isRestoringSession) {
      return const Scaffold(
        backgroundColor: Color(0xFFFFF8EC),
        body: Center(
          child: CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFECC485)),
          ),
        ),
      );
    }

    final user = widget.api.user;

    // UX-15: tanpa sesi dan bukan mode tamu, SELALU kembali ke layar sambutan.
    // Sebelumnya keputusan ini bergantung pada flag `_hasEnteredApp`/listener
    // notifier; bila listener terlewat setelah logout, Profil tetap tampil dengan
    // identitas hantu "Jemaah" dan pengguna merasa logout gagal.
    if (user == null && !_isGuest) {
      return InitialLandingPage(
        key: const ValueKey('initial_landing_page'),
        api: widget.api,
        onStart: () => setState(() {}),
        onAuthenticated: () => setState(() {}),
        onExploreAsGuest: _enterGuestMode,
      );
    }

    // RBAC Routing: Arahkan ke landing page sesuai role pengguna
    if (user != null && user.isAdminRole) {
      return AdminShellPage(
        api: widget.api,
        onLogout: () async {
          await widget.api.logout();
          if (mounted) setState(() {});
        },
      );
    }

    if (user != null && user.isMuthawwif) {
      return MuthawwifShellPage(
        api: widget.api,
        onLogout: () async {
          await widget.api.logout();
          if (mounted) setState(() {});
        },
      );
    }

    // Role Jemaah / User biasa (atau Guest) masuk ke landing page user
    return MainScreen(
      api: widget.api,
      isGuest: _isGuest && user == null,
      initialIndex: widget.initialIndex,
      initialTicketId: widget.initialTicketId,
      onBackToWelcome: _backToWelcome,
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    required this.api,
    this.onBackToWelcome,
    this.initialIndex = 0,
    this.initialTicketId,
    this.isGuest = false,
  });

  final TravelApi api;
  final VoidCallback? onBackToWelcome;

  /// Mode tamu: Tiket, Peta/SOS, dan Profil diganti ajakan masuk/daftar.
  final bool isGuest;
  final int initialIndex;
  final String? initialTicketId;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
  }

  @override
  Widget build(BuildContext context) {
    Widget currentBody;
    if (widget.isGuest && _currentIndex != 0) {
      currentBody = _buildGuestTab(_currentIndex);
    } else if (_currentIndex == 0) {
      currentBody = HomepageJemaah(
        api: widget.api,
        isGuest: widget.isGuest,
        onExplorePackages: () => setState(() => _currentIndex = widget.isGuest ? 0 : 1),
        onConsultation: () => setState(() => _currentIndex = 2),
        onLogout: () {
          widget.api.logout();
          widget.onBackToWelcome?.call();
        },
      );
    } else if (_currentIndex == 1) {
      currentBody = TicketPage(
        key: const ValueKey('ticket_page'),
        initialTicketId: widget.initialTicketId,
        api: widget.api,
      );
    } else if (_currentIndex == 2) {
      currentBody = MapsPage(
        api: widget.api,
        onBackToHome: () => setState(() => _currentIndex = 0),
      );
    } else {
      currentBody = ProfilePage(
        api: widget.api,
        onLogout: () {
          widget.api.logout();
          widget.onBackToWelcome?.call();
        },
        onNavigateToMuthawwif: () => setState(() => _currentIndex = 2),
      );
    }

    final deviceClass = DeviceScope.of(context);
    final wide = Breakpoints.isWide(deviceClass);
    final bodySwitcher = AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey<int>(_currentIndex),
        child: currentBody,
      ),
    );

    // Tombol kembali HP dari tab lain menuju Beranda dulu, baru keluar aplikasi.
    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _currentIndex = 0);
      },
      child: Scaffold(
      extendBody: true,
      body: wide
          ? Row(
              children: [
                _buildSideRail(deviceClass),
                Expanded(child: bodySwitcher),
              ],
            )
          : bodySwitcher,
      // Frame 739 — navbar melayang 250 x 57 terkunci di bawah layar, radius 100
      bottomNavigationBar: wide ? null : SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: kFloatingNavMargin),
          child: SizedBox(
            height: kFloatingNavHeight,
            child: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(100),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    width: 250,
                    height: kFloatingNavHeight,
                    color: const Color.fromRGBO(13, 10, 10, 0.15),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildNavIcon(0, Icons.home_outlined, Icons.home_rounded),
                        _buildNavIcon(1, Icons.confirmation_num_outlined, Icons.confirmation_num),
                        _buildNavIcon(2, Icons.map_outlined, Icons.map_rounded),
                        _buildNavIcon(3, Icons.person_outline, Icons.person),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// Isi tab khusus akun saat mode tamu.
  Widget _buildGuestTab(int index) {
    switch (index) {
      case 1:
        return GuestLockedView(
          key: const ValueKey('guest_ticket_tab'),
          api: widget.api,
          icon: Icons.confirmation_num_outlined,
          title: 'Masuk untuk melihat tiket Anda',
          message: 'Pesanan, status pembayaran, dan e-tiket tersedia setelah Anda masuk atau mendaftar.',
        );
      case 2:
        return GuestLockedView(
          key: const ValueKey('guest_maps_tab'),
          api: widget.api,
          icon: Icons.map_outlined,
          title: 'Peta & SOS khusus jemaah',
          message: 'Pelacakan rombongan, kontak muthawwif, dan tombol darurat SOS tersedia untuk jemaah yang sudah terdaftar.',
        );
      default:
        return GuestLockedView(
          key: const ValueKey('guest_profile_tab'),
          api: widget.api,
          icon: Icons.person_outline,
          title: 'Masuk ke akun Anda',
          message: 'Kelola profil, dokumen, visa, dan paket favorit setelah masuk atau mendaftar.',
          extraAction: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => ContactPage(api: widget.api)),
                ),
                style: TextButton.styleFrom(foregroundColor: const Color(0xFF1F1F1F)),
                child: const Text('Hubungi Kami'),
              ),
              if (widget.onBackToWelcome != null)
                TextButton(
                  onPressed: widget.onBackToWelcome,
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFF64748B)),
                  child: const Text('Kembali ke halaman awal'),
                ),
            ],
          ),
        );
    }
  }

  Widget _buildNavIcon(int index, IconData inactiveIcon, IconData activeIcon) {
    final isSelected = _currentIndex == index;
    return InkWell(
      onTap: () {
        setState(() => _currentIndex = index);
      },
      borderRadius: BorderRadius.circular(9999),
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(
          isSelected ? activeIcon : inactiveIcon,
          size: 30,
          color: const Color(0xFF19191B),
        ),
      ),
    );
  }

  /// Navigasi samping untuk HP lipat terbuka, tablet, dan desktop.
  /// Lebar ikon-saja pada kelas medium, dan berlabel pada kelas expanded.
  Widget _buildSideRail(DeviceClass deviceClass) {
    final expanded = deviceClass == DeviceClass.expanded;
    final items = const [
      ('Beranda', Icons.home_outlined, Icons.home_rounded),
      ('Tiket', Icons.confirmation_num_outlined, Icons.confirmation_num),
      ('Peta', Icons.map_outlined, Icons.map_rounded),
      ('Profil', Icons.person_outline, Icons.person),
    ];

    return Container(
      width: expanded ? 212 : 84,
      color: const Color(0xFFF6F7FB),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 22),
            Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: const Color(0xFF19191B), borderRadius: BorderRadius.circular(12)),
                alignment: Alignment.center,
                child: const Text('DI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
              ),
            ),
            const SizedBox(height: 26),
            for (var i = 0; i < items.length; i++)
              _buildRailItem(deviceClass, i, items[i].$2, items[i].$3, items[i].$1),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
              child: Text(
                expanded ? 'PROTEIN · Doa Ibu' : 'DI',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, color: Color(0xFF8A8F98)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRailItem(DeviceClass deviceClass, int index, IconData inactiveIcon, IconData activeIcon, String label) {
    final selected = _currentIndex == index;
    final expanded = deviceClass == DeviceClass.expanded;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Material(
        color: selected ? const Color(0xFFE6ECF7) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _currentIndex = index),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 12, horizontal: expanded ? 12 : 0),
            child: expanded
                ? Row(
                    children: [
                      Icon(selected ? activeIcon : inactiveIcon, size: 24, color: const Color(0xFF19191B)),
                      const SizedBox(width: 12),
                      Text(label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: const Color(0xFF19191B),
                          )),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(selected ? activeIcon : inactiveIcon, size: 26, color: const Color(0xFF19191B)),
                      const SizedBox(height: 4),
                      Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF19191B))),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
class PackageListPage extends StatefulWidget {
  const PackageListPage({super.key, required this.api});

  final TravelApi api;

  @override
  State<PackageListPage> createState() => _PackageListPageState();
}

class _PackageListPageState extends State<PackageListPage> {
  final _searchController = TextEditingController();
  late Future<Paginated<TravelPackage>> _future;
  String? _selectedCategory;

  /// Label chip -> slug kategori backend. Backend menyimpan slug
  /// ("paket-umrah", "wisata-domestik"), bukan label chip ("Umrah",
  /// "Domestik"), sehingga mengirim label apa adanya selalu menghasilkan
  /// daftar kosong.
  List<PackageCategory>? _categories;

  final List<String> _categoryChips = const [
    'Semua',
    'Umrah',
    'Wisata Halal',
    'Domestik',
    'Internasional',
  ];

  @override
  void initState() {
    super.initState();
    _fetchPackages();
  }

  String? _resolveCategorySlug(String? cat) {
    if (cat == null || cat == 'Semua') return null;
    final lower = cat.toLowerCase();
    if (lower.contains('umrah') || lower.contains('haji')) return 'paket-umrah';
    if (lower.contains('domestik')) return 'wisata-domestik';
    if (lower.contains('internasional') || lower.contains('halal')) return 'wisata-internasional';
    return lower;
  }

  void _fetchPackages() {
    _future = _loadPackages();
  }

  Future<Paginated<TravelPackage>> _loadPackages() async {
    final query = _searchController.text.trim();
    return widget.api.fetchAllPackages(
      search: query.isEmpty ? null : query,
      category: await _categorySlug(),
    );
  }

  /// Cocokkan label chip dengan nama kategori backend, lalu pakai slug-nya.
  Future<String?> _categorySlug() async {
    final label = _selectedCategory;
    if (label == null || label == 'Semua') return null;

    var categories = _categories;
    if (categories == null) {
      try {
        categories = await widget.api.categories();
        _categories = categories;
      } catch (_) {
        return _resolveCategorySlug(label);
      }
    }

    final needle = label.toLowerCase();
    for (final category in categories) {
      final name = category.name.toLowerCase();
      if (name.contains(needle) || needle.contains(name)) return category.slug;
    }
    return _resolveCategorySlug(label);
  }

  Future<void> _refresh() async {
    setState(() => _fetchPackages());
    await _future.catchError((_) => Paginated<TravelPackage>(items: const [], currentPage: 1, lastPage: 1, total: 0));
  }

  void _onSearch(String value) {
    setState(() => _fetchPackages());
  }

  void _onCategorySelected(String cat) {
    setState(() {
      _selectedCategory = cat;
      _fetchPackages();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      appBar: AppBar(
        title: const Text(
          'Katalog Paket Wisata',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppColors.textDark),
        ),
        backgroundColor: AppColors.surfaceWhite,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: AppColors.textDark),
            onPressed: _refresh,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: TextField(
              controller: _searchController,
              onSubmitted: _onSearch,
              style: const TextStyle(color: AppColors.textDark, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Cari destinasi atau paket wisata...',
                hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: AppColors.tealPrimary, size: 20),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: AppColors.textMuted, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _fetchPackages());
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppColors.surfaceWhite,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.tealPrimary, width: 1.5),
                ),
              ),
            ),
          ),

          // Horizontal Category Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: _categoryChips.map((cat) {
                final isSelected = (_selectedCategory == null && cat == 'Semua') || (_selectedCategory == cat);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: () => _onCategorySelected(cat),
                    borderRadius: BorderRadius.circular(20),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: isSelected ? AppColors.tealPrimary : AppColors.surfaceWhite,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected ? AppColors.tealDark : AppColors.border,
                        ),
                        boxShadow: [
                          if (isSelected)
                            BoxShadow(
                              color: AppColors.tealPrimary.withValues(alpha: 0.18),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                        ],
                      ),
                      child: Text(
                        cat,
                        style: TextStyle(
                          color: isSelected ? AppColors.white : AppColors.textBody,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),

          // Package List Body
          Expanded(
            child: RefreshIndicator(
              color: AppColors.tealPrimary,
              backgroundColor: AppColors.surfaceWhite,
              onRefresh: _refresh,
              child: FutureBuilder<Paginated<TravelPackage>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: 4,
                      separatorBuilder: (context, index) => const SizedBox(height: 16),
                      itemBuilder: (context, index) => Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkeletonBox(height: 140, borderRadius: 12),
                            SizedBox(height: 12),
                            SkeletonBox(width: 180, height: 18, borderRadius: 4),
                            SizedBox(height: 8),
                            SkeletonBox(width: 100, height: 14, borderRadius: 4),
                          ],
                        ),
                      ),
                    );
                  }
                  if (snapshot.hasError) {
                    return ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        const Icon(Icons.cloud_off, size: 48, color: AppColors.tealPrimary),
                        const SizedBox(height: 12),
                        Text('${snapshot.error}', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textDark)),
                        const SizedBox(height: 8),
                        Text('API: ${ApiConfig.baseUrl}', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                      ],
                    );
                  }
                  final packages = snapshot.data!.items;
                  if (packages.isEmpty) {
                    return ListView(
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(
                            child: Text('Belum ada paket wisata yang cocok.', style: TextStyle(color: AppColors.textBody)),
                          ),
                        ),
                      ],
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: packages.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final p = packages[index];
                      return Container(
                        decoration: BoxDecoration(
                          color: AppColors.surfaceWhite,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.03),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: InkWell(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => PackageDetailPage(package: p, api: widget.api),
                              ),
                            );
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: ListTile(
                            contentPadding: const EdgeInsets.all(12),
                            leading: p.image != null
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.network(
                                      p.image!,
                                      width: 60,
                                      height: 60,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Container(
                                        width: 60,
                                        height: 60,
                                        color: AppColors.tealSubtle,
                                        child: const Icon(Icons.image_not_supported, color: AppColors.textMuted),
                                      ),
                                    ),
                                  )
                                : Container(
                                    width: 60,
                                    height: 60,
                                    decoration: BoxDecoration(
                                      color: AppColors.tealSubtle,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Icon(Icons.landscape, color: AppColors.textMuted),
                                  ),
                            title: Text(
                              p.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.textDark,
                                fontSize: 15,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                [p.category?.name, p.duration].whereType<String>().join(' • '),
                                style: const TextStyle(color: AppColors.tealDark, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                            trailing: Text(
                              p.formattedPrice,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppColors.tealPrimary,
                                fontSize: 14,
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
          ),
        ],
      ),
    );
  }
}
