import 'package:material_ui/material_ui.dart';

import '../../core/api/forms_queue.dart';
import '../../theme/theme_button.dart';
import '../../theme/theme_controller.dart';
import '../auth/auth_controller.dart';
import '../forms/form_screen.dart';

/// The whole app for a form-only crew: a flat queue, no job list.
///
/// The server hands back only the forms this worker leads or is assigned to,
/// and only while they are open (`new`) or freshly signed (`completed`). One
/// form and no interaction yet -> it opens itself; the field asked for zero
/// extra taps.
class FormsQueueScreen extends StatefulWidget {
  const FormsQueueScreen({super.key, required this.auth, this.theme});

  final AuthController auth;
  final ThemeController? theme;

  @override
  State<FormsQueueScreen> createState() => _FormsQueueScreenState();
}

class _FormsQueueScreenState extends State<FormsQueueScreen> {
  FormsQueuePage _page = const FormsQueuePage();
  String _status = 'new';
  String? _error;
  bool _loading = true;

  /// Only the very first load may auto-open a form; after that the worker is
  /// the one navigating.
  bool _autoOpenTried = false;

  @override
  void initState() {
    super.initState();
    _load(autoOpen: true);
  }

  Future<void> _load({bool autoOpen = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Push whatever was filled without signal first, so the list shows the
    // server's truth and not an optimistic local state.
    await _flush(quiet: true);
    try {
      final page = await widget.auth.formsQueue(status: _status);
      if (!mounted) return;
      setState(() {
        _page = page;
        _loading = false;
      });
      if (autoOpen && !_autoOpenTried) {
        _autoOpenTried = true;
        final open = page.forms.where((item) => item.isOpen).toList();
        if (open.length == 1) {
          await _open(open.single);
        }
      }
    } on FormsQueueUnavailable {
      if (!mounted) return;
      setState(() {
        _error =
            'Sunucuda form kuyruğu modülü yok (field_operation_forms_mobile). '
            'Odoo tarafında modülü kurun.';
        _loading = false;
      });
    } on Exception catch (caught) {
      if (!mounted) return;
      setState(() {
        _error = caught.toString();
        _loading = false;
      });
    }
  }

  Future<void> _flush({bool quiet = false}) async {
    if (widget.auth.pendingCount == 0) return;
    try {
      final report = await widget.auth.flushOutbox();
      if (!mounted) return;
      if (report.rejected.isNotEmpty) {
        _toast('Gönderilemedi: ${report.rejected.first}');
      } else if (!quiet && report.synced > 0) {
        _toast('${report.synced} kayıt gönderildi');
      }
    } on Exception catch (caught) {
      if (mounted && !quiet) _toast(caught.toString());
    }
  }

  Future<void> _open(FormQueueItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FormScreen(auth: widget.auth, formId: item.id),
      ),
    );
    if (mounted) _load();
  }

  void _switchStatus(String status) {
    if (_status == status) return;
    setState(() => _status = status);
    _load();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Formlarım'),
        actions: [
          if (widget.auth.pendingCount > 0)
            TextButton.icon(
              onPressed: () => _flush(),
              icon: const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text('${widget.auth.pendingCount}'),
            ),
          if (widget.theme != null) ThemeButton(controller: widget.theme!),
          IconButton(
            tooltip: 'Çıkış',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await widget.auth.signOut();
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: Column(
          children: [
            _Filters(
              status: _status,
              openCount: _page.countOf('new'),
              doneCount: _page.countOf('completed'),
              onChanged: _switchStatus,
            ),
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _page.forms.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _load, child: const Text('Tekrar dene')),
        ],
      );
    }
    if (_page.forms.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            _status == 'new'
                ? 'Yapılacak form yok. Yeni form atandığında burada görünür.'
                : 'İmzalanmış form yok.',
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _load, child: const Text('Yenile')),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: _page.forms.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) => _FormCard(
        item: _page.forms[index],
        onTap: () => _open(_page.forms[index]),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.status,
    required this.openCount,
    required this.doneCount,
    required this.onChanged,
  });

  final String status;
  final int openCount;
  final int doneCount;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          ChoiceChip(
            label: Text('Yapılacak${openCount > 0 ? ' ($openCount)' : ''}'),
            selected: status == 'new',
            onSelected: (_) => onChanged('new'),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: Text('İmzalanan${doneCount > 0 ? ' ($doneCount)' : ''}'),
            selected: status == 'completed',
            onSelected: (_) => onChanged('completed'),
          ),
        ],
      ),
    );
  }
}

class _FormCard extends StatelessWidget {
  const _FormCard({required this.item, required this.onTap});

  final FormQueueItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = [
      if (item.customerName.isNotEmpty) item.customerName,
      if (item.city.isNotEmpty) item.city,
      if (item.operationSubject.isNotEmpty) item.operationSubject,
    ].join(' · ');

    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.reference.isEmpty ? 'Form' : item.reference,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  _StatusBadge(
                    open: item.isOpen,
                    signed: item.signed,
                    scheme: scheme,
                  ),
                ],
              ),
              if (item.subject.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(item.subject),
              ],
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  if (item.serviceType.isNotEmpty)
                    Text(
                      item.serviceType,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  const Spacer(),
                  Text(
                    item.startDate == null ? '' : _shortDate(item.startDate!),
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// `2026-12-05 08:30:00` -> `05.12.2026 08:30`; the worker reads local time.
  static String _shortDate(String value) {
    final parts = value.split(' ');
    final date = parts.first.split('-');
    if (date.length != 3) return value;
    final time = parts.length > 1 ? parts[1] : '';
    final clock = time.length >= 5 ? time.substring(0, 5) : '';
    return '${date[2]}.${date[1]}.${date[0]}${clock.isEmpty ? '' : ' $clock'}';
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.open,
    required this.signed,
    required this.scheme,
  });

  final bool open;
  final bool signed;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final label = open
        ? 'Yapılacak'
        : signed
        ? 'İmzalı'
        : 'Tamamlandı';
    final color = open ? scheme.primary : scheme.tertiary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}
