import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../models/assistant_models.dart';
import '../../models/models.dart';
import '../../models/muthawwif_contact_info.dart';
import '../../services/assistant_api.dart';
import '../../services/travel_api.dart';
import '../../services/whatsapp_contact_service.dart';
import 'assistant_controller.dart';
import 'assistant_tokens.dart';

/// Lima saran awal dari frame Figma 669:1069 / S1. Urutan dan redaksi disalin
/// apa adanya dari `reference_spec.json`; jangan mengarang saran baru.
const List<String> kAssistantSuggestions = <String>[
  'Dokumen apa saja yang diperlukan?',
  'Apa saja yang termasuk dalam paket Umrah?',
  'Berapa lama durasi perjalanan Umrah?',
  'Apakah ada pemandu wisata selama perjalanan?',
  'Apakah ada manasik umrah sebelum keberangkatan?',
];

Future<void> showAssistantPanel(
  BuildContext context, {
  required TravelApi api,
  String? userName,
  VoidCallback? onViewPackages,
}) {
  // Figma 669:1069 = layar penuh, bukan bottom sheet.
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => AssistantPanel(
        api: api,
        userName: userName,
        onViewPackages: onViewPackages,
      ),
    ),
  );
}

class _ChatMessage {
  const _ChatMessage.user(this.text)
      : fromUser = true,
        tone = null,
        cards = const [],
        showCta = false;

  const _ChatMessage.assistant(
    this.text, {
    this.tone,
    this.showCta = false,
  })  : fromUser = false,
        cards = const [];

  const _ChatMessage.cards(this.cards)
      : fromUser = false,
        tone = null,
        text = '',
        showCta = false;

  final String text;
  final bool fromUser;
  final AssistantStatus? tone;
  final List<TravelPackage> cards;
  final bool showCta;
}

class AssistantPanel extends StatefulWidget {
  const AssistantPanel({
    super.key,
    required this.api,
    this.userName,
    this.onViewPackages,
  });

  final TravelApi api;
  final String? userName;
  final VoidCallback? onViewPackages;

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel>
    with WidgetsBindingObserver {
  late final AssistantController _controller =
      AssistantController(AssistantApi(widget.api.client));
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _inputFocus = FocusNode();
  final List<_ChatMessage> _messages = [];
  final Set<String> _asked = {};

  String? _contactNote;
  int _cardSeq = 0;

  /// UX-13: status "Online" di header harus jujur. Setelah balasan 503/error,
  /// header menampilkan "Tidak tersedia" sampai ada balasan sehat lagi.
  bool _serviceUnavailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _inputFocus.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inputFocus.removeListener(_onFocusChanged);
    _inputFocus.dispose();
    _controller.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // Keyboard muncul/hilang: jaga pesan terakhir tetap terlihat.
    _scrollDown();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _controller.isBusy) return;
    _input.clear();
    _asked.add(text);
    setState(() {
      _messages.add(_ChatMessage.user(text));
      _contactNote = null;
    });
    _scrollDown();
    await _controller.ask(text);
    if (!mounted) return;
    final reply = _controller.reply;
    setState(() {
      _serviceUnavailable = _controller.state == AssistantChatState.error ||
          _controller.state == AssistantChatState.unavailable ||
          reply?.status == AssistantStatus.unavailable;
      if (reply != null && reply.hasAnswer) {
        _messages.add(_ChatMessage.assistant(
          reply.answer!,
          showCta: widget.onViewPackages != null &&
              reply.sources.any((s) => s.isPackage),
        ));
      } else if (_controller.state == AssistantChatState.error) {
        _messages.add(_ChatMessage.assistant(
          _controller.errorMessage ?? 'Jawaban belum diterima.',
          tone: AssistantStatus.unavailable,
        ));
      } else if (reply != null) {
        // `answered` tanpa teks bukan jawaban resmi (lihat `hasAnswer`): jangan
        // biarkan bubble kosong, tampilkan sebagai layanan tidak tersedia.
        final tone = reply.status == AssistantStatus.answered
            ? AssistantStatus.unavailable
            : reply.status;
        final message = reply.message?.trim() ?? '';
        final fallback = tone == AssistantStatus.outOfScope
            ? _naturalOutOfScopeText
            : _statusText(tone);
        _messages.add(_ChatMessage.assistant(
          message.isEmpty ? fallback : (tone == AssistantStatus.outOfScope ? _naturalOutOfScopeText : message),
          tone: tone,
        ));
      }
    });
    _scrollDown();
    if (reply != null && reply.hasAnswer) await _loadCards(reply);
  }

  /// Kartu paket hanya dari katalog resmi: sumber `package-<id>` dipetakan ke
  /// id paket yang benar-benar ada di API. Tidak ada tebakan dari teks.
  Future<void> _loadCards(AssistantReply reply) async {
    final ids = <int>{};
    for (final s in reply.sources) {
      if (!s.isPackage) continue;
      final m = RegExp(r'^package-(\d+)$').firstMatch((s.id ?? '').trim());
      if (m != null) ids.add(int.parse(m.group(1)!));
    }
    if (ids.isEmpty) return;
    final seq = ++_cardSeq;
    List<TravelPackage> all;
    try {
      all = await widget.api.allPackages();
    } catch (_) {
      return; // gagal katalog: jawaban tetap, tanpa kartu palsu
    }
    if (!mounted || seq != _cardSeq) return;
    final matched = all.where((p) => ids.contains(p.id)).toList();
    if (matched.isEmpty) return;
    setState(() {
      _messages.add(_ChatMessage.cards(matched));
    });
    _scrollDown();
  }

  /// UX-13: jawaban out-of-scope yang manusiawi, bukan pengulangan pesan kaku.
  static const String _naturalOutOfScopeText =
      'Maaf, pertanyaan itu di luar layanan Travel Doa Ibu. Saya bisa bantu soal paket '
      'perjalanan, jadwal keberangkatan, dokumen, manasik, dan pembayaran. Untuk hal lain, '
      'silakan hubungi muthawwif atau admin travel.';

  String _statusText(AssistantStatus s) {
    switch (s) {
      case AssistantStatus.unknown:
        return 'Asisten belum punya informasi resmi untuk pertanyaan ini.';
      case AssistantStatus.outOfScope:
        return _naturalOutOfScopeText;
      case AssistantStatus.unavailable:
        return 'Layanan asisten sedang tidak tersedia. Coba lagi nanti.';
      case AssistantStatus.answered:
        return '';
    }
  }

  void _scrollDown({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate && _scroll.position.pixels < target) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  Future<bool> _launch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  Future<void> _openWhatsApp() async {
    final service = WhatsAppContactService(widget.api.client, opener: _launch);
    MuthawwifContactInfo? info;
    try {
      info = await service.fetch();
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        // Pesan server tidak pernah ditampilkan; cukup alasan yang aman.
        if (!mounted) return;
        setState(() => _contactNote = e.statusCode == 401
            ? 'Sesi Anda berakhir. Silakan masuk kembali.'
            : 'Akun ini tidak memiliki akses ke kontak muthawwif.');
        return;
      }
      info = null;
    } catch (_) {
      info = null;
    }
    if (!mounted) return;
    if (info == null || !info.hasUsableWhatsApp) {
      // UX-13: bila kontak muthawwif belum ada (atau gagal dimuat), tawarkan
      // WhatsApp admin travel sebagai jalur kontak cadangan yang nyata.
      final opened = await _openAdminWhatsApp();
      if (!mounted) return;
      if (opened) {
        setState(() => _contactNote =
            'Membuka WhatsApp admin travel. Tidak ada pesan yang dikirim otomatis.');
      } else if (info != null) {
        setState(() => _contactNote = info!.unavailableLabel);
      } else {
        setState(() => _contactNote =
            'Kontak muthawwif belum bisa dimuat. Periksa koneksi lalu coba lagi.');
      }
      return;
    }
    final opened = await service.openWhatsApp(info);
    if (!mounted) return;
    setState(() => _contactNote = opened
        ? 'Membuka WhatsApp muthawwif. Tidak ada pesan yang dikirim otomatis.'
        : 'WhatsApp tidak bisa dibuka di perangkat ini.');
  }

  /// Hubungi admin travel via WhatsApp publik (`/settings` → whatsapp_number).
  /// Tidak mengirim pesan otomatis dan tidak memakai nomor contoh seeder.
  Future<bool> _openAdminWhatsApp() async {
    try {
      final settings = await widget.api.settings();
      final raw = (settings['whatsapp_number'] ?? '').toString();
      final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length < 8 || digits == '6281234567890') return false;
      return _launch(Uri.https('wa.me', '/$digits'));
    } catch (_) {
      return false;
    }
  }

  /// Eskalasi WhatsApp hanya dari kontrak respons (`canEscalate`), bukan dari
  /// state UI: `answered` tanpa teks dan status tak dikenal sama-sama berakhir
  /// di state `unavailable`, dan keduanya TIDAK boleh menawarkan WhatsApp.
  bool get _canEscalate => _controller.reply?.canEscalate == true;

  List<String> get _followUps {
    if (_messages.isEmpty) return const [];
    final used = <String>{..._asked};
    return kAssistantSuggestions.where((s) => !used.contains(s)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      backgroundColor: AssistantTokens.bg,
      // Tinggi diatur manual supaya composer tidak dobel dengan safe-area.
      resizeToAvoidBottomInset: false,
      body: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: Column(
          children: [
            _header(),
            Expanded(child: _body()),
            if (_followUps.isNotEmpty) _followUpRow(),
            _composer(keyboardOpen: keyboard > 0),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      key: const ValueKey('assistant-header'),
      color: AssistantTokens.gold,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: AssistantTokens.headerHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
            child: Row(
              children: [
                _headerAvatar(),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        AssistantTokens.headerTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AssistantTokens.titleSize,
                          fontWeight: FontWeight.w700,
                          color: AssistantTokens.ink,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: _serviceUnavailable
                                  ? const Color(0xFFDC2626)
                                  : AssistantTokens.online,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _serviceUnavailable ? 'Tidak tersedia' : 'Online',
                            style: TextStyle(
                              fontSize: AssistantTokens.statusSize,
                              color: AssistantTokens.ink.withValues(alpha: 0.75),
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _RoundHeaderButton(
                  tooltip: 'Kembali',
                  icon: Icons.arrow_back_ios_new_rounded,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                _RoundHeaderButton(
                  tooltip: 'Tutup',
                  icon: Icons.close_rounded,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerAvatar() {
    return Container(
      width: AssistantTokens.headerAvatar,
      height: AssistantTokens.headerAvatar,
      decoration: const BoxDecoration(
        color: AssistantTokens.surface,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: ClipOval(
        child: Image.asset(
          AssistantTokens.avatarAsset,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(
            Icons.support_agent,
            size: 22,
            color: AssistantTokens.ink,
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final empty = _messages.isEmpty;
    final rows = <Widget>[
      _dateChip(),
      if (empty) ...[
        const SizedBox(height: 14),
        _assistantRow(
          bubble: _AssistantBubble(
            children: _richText(_greeting(), AssistantTokens.bodyStyle),
          ),
        ),
        const SizedBox(height: 22),
        Padding(
          padding: const EdgeInsets.only(left: 36),
          child: Text(
            AssistantTokens.suggestionsLabel,
            style: const TextStyle(
              fontSize: 12,
              color: AssistantTokens.dateText,
              height: 1.3,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in kAssistantSuggestions) ...[
                _SuggestionChip(
                  label: s,
                  onTap: () => _send(s),
                  multiline: true,
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ] else ...[
        for (var i = 0; i < _messages.length; i++) ...[
          if (i > 0)
            SizedBox(
              height: _messages[i].fromUser != _messages[i - 1].fromUser
                  ? 16
                  : 10,
            ),
          _message(_messages[i]),
        ],
        if (_controller.isBusy) ...[
          const SizedBox(height: 16),
          _typingRow(),
        ],
        if (_canEscalate) ...[
          const SizedBox(height: 12),
          _escalation(),
        ],
      ],
    ];

    return Container(
      color: AssistantTokens.surface,
      child: SelectionArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          children: rows,
        ),
      ),
    );
  }

  String _greeting() {
    final name = widget.userName?.trim();
    final who = (name == null || name.isEmpty) ? '' : ', $name';
    return "Assalamu'alaikum$who! Saya Asisten AI Doa Ibu. Ada yang bisa saya "
        'bantu seputar paket perjalanan Anda?';
  }

  Widget _dateChip() {
    return Center(
      child: Container(
        key: const ValueKey('assistant-date'),
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AssistantTokens.surface,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AssistantTokens.border),
        ),
        child: const Text(
          AssistantTokens.dateSeparator,
          style: TextStyle(
            fontSize: 11,
            color: AssistantTokens.dateText,
            height: 1.2,
          ),
        ),
      ),
    );
  }

  Widget _message(_ChatMessage m) {
    if (m.cards.isNotEmpty) return _cardList(m.cards);
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          key: const ValueKey('assistant-user-bubble'),
          constraints: const BoxConstraints(
            maxWidth: AssistantTokens.bubbleMaxWidth,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AssistantTokens.bubbleHPad,
            vertical: AssistantTokens.bubbleVPad,
          ),
          decoration: BoxDecoration(
            color: AssistantTokens.gold,
            borderRadius: AssistantTokens.bubbleCorners(fromUser: true),
          ),
          child: Text.rich(
            TextSpan(
              children: _inlineSpans(m.text, AssistantTokens.bodyStyle),
            ),
          ),
        ),
      );
    }
    return _assistantRow(
      bubble: _AssistantBubble(
        width: m.showCta ? AssistantTokens.bubbleMaxWidth : null,
        children: [
          ..._richText(m.text, AssistantTokens.bodyStyle),
          if (m.showCta) ...[
            const SizedBox(height: 12),
            _InlineCta(
              label: AssistantTokens.packageCta,
              onTap: () {
                Navigator.of(context).maybePop();
                widget.onViewPackages?.call();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _assistantRow({required Widget bubble}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: ClipOval(
            child: Image.asset(
              AssistantTokens.avatarAsset,
              width: AssistantTokens.msgAvatar,
              height: AssistantTokens.msgAvatar,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox(
                width: AssistantTokens.msgAvatar,
                height: AssistantTokens.msgAvatar,
              ),
            ),
          ),
        ),
        const SizedBox(width: AssistantTokens.msgAvatarGap),
        Flexible(child: bubble),
      ],
    );
  }

  Widget _typingRow() {
    return Row(
      key: const ValueKey('assistant-typing'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ClipOval(
          child: Image.asset(
            AssistantTokens.avatarAsset,
            width: AssistantTokens.msgAvatar,
            height: AssistantTokens.msgAvatar,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              width: AssistantTokens.msgAvatar,
              height: AssistantTokens.msgAvatar,
            ),
          ),
        ),
        const SizedBox(width: AssistantTokens.msgAvatarGap),
        const _TypingDots(),
        const SizedBox(width: 10),
        const Flexible(
          child: Text(
            AssistantTokens.typingLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AssistantTokens.smallTextSize,
              color: AssistantTokens.secondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _cardList(List<TravelPackage> cards) {
    return Padding(
      padding: const EdgeInsets.only(left: 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in cards) ...[
            _PackageCardView(package: p, onTap: widget.onViewPackages),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _escalation() {
    return Padding(
      padding: const EdgeInsets.only(left: 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: Material(
              color: AssistantTokens.surface,
              borderRadius: BorderRadius.circular(AssistantTokens.chipRadius),
              child: InkWell(
                borderRadius: BorderRadius.circular(AssistantTokens.chipRadius),
                onTap: _openWhatsApp,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      AssistantTokens.chipRadius,
                    ),
                    border: Border.all(
                      color: AssistantTokens.gold,
                      width: 1.2,
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 16,
                        color: AssistantTokens.ink,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Hubungi Muthawwif via WhatsApp',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AssistantTokens.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_contactNote != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4, right: 4),
              child: Text(
                _contactNote!,
                style: const TextStyle(
                  fontSize: AssistantTokens.smallTextSize,
                  color: AssistantTokens.dateText,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _followUpRow() {
    final items = _followUps;
    return Container(
      color: AssistantTokens.surface,
      height: 40,
      margin: const EdgeInsets.only(top: 4),
      child: ListView.separated(
        key: const ValueKey('assistant-followups'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => _SuggestionChip(
          label: items[i],
          onTap: () => _send(items[i]),
        ),
      ),
    );
  }

  Widget _composer({required bool keyboardOpen}) {
    final canSend = _input.text.trim().isNotEmpty && !_controller.isBusy;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottom = keyboardOpen ? 8.0 : (safeBottom > 0 ? safeBottom : 12.0);
    return Container(
      color: AssistantTokens.bg,
      padding: EdgeInsets.fromLTRB(16, 6, 16, bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(
                minHeight: AssistantTokens.inputHeight,
                maxHeight: 132,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: AssistantTokens.surface,
                borderRadius: BorderRadius.circular(
                  AssistantTokens.inputHeight / 2,
                ),
                border: Border.all(
                  color: _inputFocus.hasFocus
                      ? AssistantTokens.gold
                      : AssistantTokens.border,
                  width: _inputFocus.hasFocus ? 1.4 : 1,
                ),
              ),
              child: TextField(
                key: const ValueKey('assistant-input'),
                controller: _input,
                focusNode: _inputFocus,
                minLines: 1,
                maxLines: 4,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(AssistantApi.maxMessageLength),
                ],
                textInputAction: TextInputAction.newline,
                onChanged: (_) => setState(() {}),
                style: AssistantTokens.bodyStyle.copyWith(fontSize: 14),
                cursorColor: AssistantTokens.ink,
                decoration: InputDecoration.collapsed(
                  hintText: AssistantTokens.placeholder,
                  hintStyle: const TextStyle(
                    fontSize: 14,
                    color: AssistantTokens.secondary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            key: const ValueKey('assistant-send'),
            width: AssistantTokens.sendSize,
            height: AssistantTokens.sendSize,
            decoration: const BoxDecoration(
              color: AssistantTokens.gold,
              shape: BoxShape.circle,
            ),
            child: IconButton(
              tooltip: 'Kirim',
              onPressed: canSend ? () => _send() : null,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(
                width: AssistantTokens.sendSize,
                height: AssistantTokens.sendSize,
              ),
              icon: const Icon(
                Icons.send_rounded,
                size: 20,
                color: AssistantTokens.ink,
              ),
              disabledColor: AssistantTokens.ink,
              color: AssistantTokens.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// Bubble putih asisten dengan border tipis dan sudut kiri-atas lebih rapat.
class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({required this.children, this.width});

  final List<Widget> children;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      constraints: BoxConstraints(
        maxWidth: AssistantTokens.bubbleMaxWidth,
        minWidth: width ?? 0,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AssistantTokens.bubbleHPad,
        vertical: AssistantTokens.bubbleVPad,
      ),
      decoration: BoxDecoration(
        color: AssistantTokens.surface,
        borderRadius: AssistantTokens.bubbleCorners(fromUser: false),
        border: Border.all(color: AssistantTokens.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

/// CTA emas di dalam bubble jawaban (S4, S5).
class _InlineCta extends StatelessWidget {
  const _InlineCta({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      width: double.infinity,
      child: Material(
        color: AssistantTokens.gold,
        borderRadius: BorderRadius.circular(17),
        child: InkWell(
          borderRadius: BorderRadius.circular(17),
          onTap: onTap,
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AssistantTokens.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chip saran: putih, border emas 1.2, radius 16, ikon sparkle #8A6A3A.
class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({
    required this.label,
    required this.onTap,
    this.multiline = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool multiline;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AssistantTokens.surface,
      borderRadius: BorderRadius.circular(AssistantTokens.chipRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(AssistantTokens.chipRadius),
        onTap: onTap,
        child: Container(
          key: ValueKey('assistant-chip-$label'),
          height: multiline ? null : AssistantTokens.chipHeight,
          constraints: const BoxConstraints(minHeight: AssistantTokens.chipHeight),
          padding: multiline
              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 7)
              : const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AssistantTokens.chipRadius),
            border: Border.all(color: AssistantTokens.gold, width: 1.2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                multiline ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(top: multiline ? 2 : 0),
                child: const Icon(
                  Icons.auto_awesome,
                  size: 13,
                  color: AssistantTokens.sparkle,
                ),
              ),
              const SizedBox(width: 7),
              if (multiline)
                Flexible(child: Text(label, style: AssistantTokens.chipStyle))
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AssistantTokens.chipStyle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tiga titik typing: 8 px, opacity 1 / .65 / .35 sesuai S2. Animasi hanya
/// berjalan saat aplikasi foreground supaya tidak ada ticker abadi.
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _foreground = false;

  static const List<double> _base = [1, 0.65, 0.35];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState ==
        AppLifecycleState.resumed;
    if (_foreground) _pulse.repeat(reverse: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AssistantTokens.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AssistantTokens.border),
      ),
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              _dot((_base[i] - 0.35 * _pulse.value).clamp(0.2, 1)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dot(double opacity) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: AssistantTokens.sparkle.withValues(alpha: opacity),
          shape: BoxShape.circle,
        ),
      );
}

class _RoundHeaderButton extends StatelessWidget {
  const _RoundHeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.55),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 16, color: AssistantTokens.ink),
          ),
        ),
      ),
    );
  }
}

class _PackageCardView extends StatelessWidget {
  const _PackageCardView({required this.package, this.onTap});

  final TravelPackage package;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(
        maxWidth: AssistantTokens.bubbleMaxWidth,
      ),
      decoration: BoxDecoration(
        color: AssistantTokens.surface,
        borderRadius: BorderRadius.circular(AssistantTokens.bubbleRadius),
        border: Border.all(color: AssistantTokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (package.image != null && package.image!.isNotEmpty)
              Image.network(
                package.image!,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(
                  width: 72,
                  height: 72,
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      package.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AssistantTokens.ink,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (package.duration != null &&
                            package.duration!.isNotEmpty)
                          package.duration!,
                        package.formattedPrice,
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AssistantTokens.dateText,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    // Kartu adalah CTA katalog: labelnya sama dengan CTA di
                    // bubble supaya aksi "lihat paket" konsisten (S4).
                    const Text(
                      AssistantTokens.packageCta,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AssistantTokens.sparkle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> _richText(String text, TextStyle base) {
  final blocks = <Widget>[];
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      blocks.add(const _Gap());
      continue;
    }
    final bullet = RegExp(r'^\s*[-•*]\s+').firstMatch(line);
    if (bullet != null) {
      blocks.add(_bulletRow(line.substring(bullet.end), base));
    } else {
      blocks.add(
        Text.rich(TextSpan(children: _inlineSpans(line, base))),
      );
    }
  }
  // Buang jarak kosong di awal/akhir jawaban (jangan sentuh baris checklist).
  while (blocks.isNotEmpty && blocks.first is _Gap) {
    blocks.removeAt(0);
  }
  while (blocks.isNotEmpty && blocks.last is _Gap) {
    blocks.removeLast();
  }
  return blocks;
}

/// Penanda jarak antar-paragraf; dibedakan dari baris checklist saat merapikan
/// blok kosong di awal/akhir jawaban.
class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) => const SizedBox(height: 8);
}

Widget _bulletRow(String text, TextStyle base) {
  // Baris checklist setinggi 19 px seperti SVG, tetapi boleh tumbuh bila teks
  // panjang supaya tidak terpotong di layar sempit.
  return ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 19),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 14,
          height: 14,
          margin: const EdgeInsets.only(top: 2.4),
          decoration: const BoxDecoration(
            color: AssistantTokens.checkCircle,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_rounded,
            size: 10,
            color: AssistantTokens.sparkle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text.rich(TextSpan(children: _inlineSpans(text, base)))),
      ],
    ),
  );
}

/// `**teks**` menjadi bold (S5 menebalkan angka durasi).
List<InlineSpan> _inlineSpans(String text, TextStyle base) {
  final spans = <InlineSpan>[];
  final parts = text.split('**');
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].isEmpty) continue;
    spans.add(TextSpan(
      text: parts[i],
      style: i.isOdd ? base.copyWith(fontWeight: FontWeight.w700) : base,
    ));
  }
  return spans;
}
