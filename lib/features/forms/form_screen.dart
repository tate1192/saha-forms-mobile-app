import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/api/form_models.dart';
import '../../core/api/mobile_api.dart';
import '../auth/auth_controller.dart';
import 'signature_pad.dart';

/// Renders whatever the server's schema says: no field name is hardcoded here.
class FormScreen extends StatefulWidget {
  const FormScreen({super.key, required this.auth, required this.formId});

  final AuthController auth;
  final int formId;

  @override
  State<FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<FormScreen> {
  /// System fields the worker never edits. `end_date` stays out of this list:
  /// the field is the form's "Bitiş tarihi" and the worker fills it when the
  /// job ends; the server still wins via the `readonly` flag when it wants to.
  static const _hidden = {
    'name',
    'status',
    'operation_id',
    'signed',
    'person_ids',
    'customer_signed_by',
    'staff_signed_by',
    'signed_on',
    'start_date',
  };

  FormDetail? _form;
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, dynamic> _values = {};
  final Map<String, String> _selections = {};
  List<Map<String, dynamic>> _lines = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final form = await widget.auth.formDetail(widget.formId);
      for (final controller in _controllers.values) {
        controller.dispose();
      }
      _controllers.clear();
      _values
        ..clear()
        ..addAll(form.values);
      _selections.clear();
      for (final spec in form.fields) {
        final raw = form.values[spec.name];
        if (spec.type == 'selection') {
          _selections[spec.name] = raw is String ? raw : '';
        } else if (_isText(spec)) {
          _controllers[spec.name] = TextEditingController(text: plainText(raw));
        }
      }
      _lines = [
        for (final record
            in form.lines?.records ?? const <Map<String, dynamic>>[])
          Map<String, dynamic>.from(record),
      ];
      if (!mounted) return;
      setState(() {
        _form = form;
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

  bool _isText(FormFieldSpec spec) =>
      spec.type == 'char' ||
      spec.type == 'text' ||
      spec.type == 'html' ||
      spec.type == 'integer' ||
      spec.type == 'float' ||
      spec.type == 'date' ||
      spec.type == 'datetime';

  bool _isDate(FormFieldSpec spec) =>
      spec.type == 'date' || spec.type == 'datetime';

  List<FormFieldSpec> get _visibleFields =>
      (_form?.fields ?? const <FormFieldSpec>[])
          .where((spec) => !_hidden.contains(spec.name))
          .toList();

  Map<String, dynamic> _collectValues() {
    final values = <String, dynamic>{};
    for (final spec in _visibleFields) {
      if (_isText(spec)) {
        final text = _controllers[spec.name]?.text ?? '';
        values[spec.name] = spec.type == 'integer' || spec.type == 'float'
            ? num.tryParse(text.replaceAll(',', '.')) ?? 0
            : text;
      } else if (spec.type == 'boolean') {
        values[spec.name] = _values[spec.name] == true;
      } else if (spec.type == 'selection') {
        values[spec.name] = _selections[spec.name] ?? '';
      } else if (spec.isRelation) {
        // The server returns many2one as {id, name} and many2many as a list
        // of them; form_save accepts both shapes back.
        final value = _values[spec.name];
        if (value != null) values[spec.name] = value;
      }
    }
    return values;
  }

  Future<bool> _save({bool quiet = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.auth.saveForm(
        widget.formId,
        _collectValues(),
        _form?.lines == null ? null : _lines,
        expectedWriteDate: _form?.writeDate,
      );
      if (!mounted) return false;
      final form = result.form;
      if (form != null) setState(() => _form = form);
      if (result.queued) {
        if (!quiet) {
          _toast(
            'Bağlantı yok. Form cihazda saklandı, bağlantı gelince gönderilecek.',
          );
        }
        return false;
      }
      if (!quiet) _toast('Kaydedildi');
      return true;
    } on ApiException catch (caught) {
      if (!mounted) return false;
      if (caught.isConflict) {
        // The office won the race: show its record next to the worker's
        // values, let him pick per field, retry with the fresh version.
        await _resolveConflict(caught);
        return false;
      }
      setState(() => _error = caught.toString());
      return false;
    } on Exception catch (caught) {
      if (!mounted) return false;
      setState(() => _error = caught.toString());
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _complete() async {
    setState(() => _busy = true);
    try {
      // Save first so the values reach the office before "completed". When
      // offline both the save and the completion are queued in this order.
      await _save(quiet: true);
      if (!mounted) return;
      // A non-offline save failure is already in _error: do not claim success.
      if (_error != null) {
        _toast('Form kaydedilemedi: $_error');
        return;
      }
      setState(() => _busy = true);
      final form = await widget.auth.completeForm(
        widget.formId,
        expectedWriteDate: _form?.writeDate,
      );
      if (!mounted) return;
      if (form == null) {
        _toast(
          'Bağlantı yok. Form cihazda saklandı, bağlantı gelince tamamlanacak.',
        );
        return;
      }
      setState(() => _form = form);
      _toast('Form tamamlandı, ofise düştü');
    } on Exception catch (caught) {
      if (!mounted) return;
      setState(() => _error = caught.toString());
      _toast(caught.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// The live 409 path (issue #16): the server sent back its current record
  /// in `error.details.current`. Show only the fields that actually differ —
  /// when nothing differs the retry happens silently, so a plain version bump
  /// costs the worker no taps — then save again against the fresh `write_date`.
  Future<void> _resolveConflict(ApiException error) async {
    final current = error.details?['current'];
    if (current is! Map) {
      // No office record to compare against: keep the old visible error.
      if (mounted) setState(() => _error = error.message);
      return;
    }
    final server = FormDetail.fromJson(current.cast<String, dynamic>());
    final serverStatus = current['status'] is String
        ? current['status'] as String
        : null;

    final rows = <_ConflictRow>[];
    for (final spec in _visibleFields) {
      final mine = _mineValue(spec);
      final office = _officeValue(spec, server);
      if (mine != office) {
        rows.add(
          _ConflictRow(
            name: spec.name,
            label: spec.label,
            mine: mine,
            office: office,
          ),
        );
      }
    }
    if (!mounted) return;

    Set<String> takeOffice = const {};
    if (rows.isNotEmpty) {
      final picked = await showModalBottomSheet<Set<String>>(
        context: context,
        isScrollControlled: true,
        builder: (context) => _ConflictSheet(rows: rows),
      );
      if (picked == null) {
        // Dismissed without deciding: the form stays as typed, but say why
        // the save did not go through.
        if (mounted) setState(() => _error = error.message);
        return;
      }
      takeOffice = picked;
    }

    // Apply the per-field choices into the live form state, then take the
    // office version (and status, when it sent one) so the retry passes the
    // optimistic-lock check. Typed lines are the worker's edits: a line-level
    // merge is out of scope here (issue text), field values decide the form.
    for (final name in takeOffice) {
      final spec = _visibleFields.firstWhere((s) => s.name == name);
      final raw = server.values[name];
      if (_isText(spec)) {
        _controllers[name]?.text = plainText(raw);
      } else if (spec.type == 'selection') {
        _selections[name] = raw is String ? raw : '';
      } else if (spec.type == 'boolean') {
        _values[name] = raw == true;
      } else if (spec.isRelation) {
        _values[name] = raw;
      }
    }
    if (!mounted) return;
    setState(() {
      _form = _form!.copyWith(
        writeDate: server.writeDate ?? error.details?['write_date'] as String?,
        status: serverStatus,
      );
    });
    await _save();
  }

  /// The worker's current on-screen value for a field, as display text.
  String _mineValue(FormFieldSpec spec) {
    if (_isText(spec)) {
      return (_controllers[spec.name]?.text ?? '').trim();
    }
    if (spec.type == 'selection') {
      return _selectionLabel(spec, _selections[spec.name] ?? '');
    }
    if (spec.type == 'boolean') {
      return _values[spec.name] == true ? 'Evet' : 'Hayır';
    }
    if (spec.isRelation) return _relationLabel(_values[spec.name]);
    return '';
  }

  /// The office's stored value for the same field, in the same shape.
  String _officeValue(FormFieldSpec spec, FormDetail server) {
    final raw = server.values[spec.name];
    if (_isText(spec)) return plainText(raw).trim();
    if (spec.type == 'selection') {
      return _selectionLabel(spec, raw is String ? raw : '');
    }
    if (spec.type == 'boolean') return raw == true ? 'Evet' : 'Hayır';
    if (spec.isRelation) return _relationLabel(raw);
    return '';
  }

  String _selectionLabel(FormFieldSpec spec, String key) =>
      spec.selection[key] ?? key;

  Future<void> _captureSignature() async {
    final form = _form;
    if (form == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _SignatureSheet(
          staffName: widget.auth.session?.user.name ?? '',
          onSigned: (kind, name, image) async {
            final accepted = await submitSignature(kind, name, image);
            // Close the sheet only when the signature actually landed (live
            // or queued); on a save/sign failure it stays open for a retry.
            if (accepted && context.mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  /// Issue #16 review (blocker): the `/signature` endpoint writes the form on
  /// the server, so it bumps `write_date`. Saving *after* signing therefore
  /// always sent a stamp older than the one that write created → a
  /// deterministic 409 that wiped the worker's solution. The fix is the same
  /// rule `_complete` uses: **save first, then sign**, and never sign over a
  /// failed save. Returns true when the signature was sent or queued.
  Future<bool> submitSignature(
    String kind,
    String name,
    Uint8List image,
  ) async {
    final form = _form;
    if (form == null) return false;

    // Save first. A real error sets _error; an offline save only queues
    // (_error stays null) and the signature queues behind it in the same order.
    await _save(quiet: true);
    if (!mounted || _error != null) {
      _toast('Form kaydedilemedi, imza alınmadı.');
      return false;
    }

    try {
      // Use the write_date the save response returned, not the one loaded
      // before signing, so the server's conflict check passes.
      final sent = await widget.auth.signForm(
        formId: form.id,
        kind: kind,
        name: name,
        imageBase64: base64Encode(image),
        expectedWriteDate: _form?.writeDate,
      );
      if (sent) {
        await _load();
        return true;
      }
      _toast(
        'Bağlantı yok. İmza cihazda saklandı, bağlantı gelince gönderilecek.',
      );
      return true; // queued: the pad's work is safe, close the sheet
    } on Exception catch (caught) {
      if (mounted) _toast(caught.toString());
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
    return Scaffold(
      appBar: AppBar(
        title: Text(form?.reference ?? 'Form'),
        actions: [
          if (form != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Chip(
                  label: Text(_statusLabel(form.status)),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : form == null
          ? Center(child: Text(_error ?? 'Form yüklenemedi'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
              children: [
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(_error!),
                  ),
                ..._visibleFields.map(_buildField),
                if (form.lines != null) _buildLines(form.lines!),
                const SizedBox(height: 16),
                _signatureSummary(form),
              ],
            ),
      bottomNavigationBar: form == null || !form.isOpen
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _captureSignature,
                        icon: const Icon(Icons.draw_outlined),
                        label: const Text('İmza'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy ? null : () => _save(),
                        child: const Text('Kaydet'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy ? null : _complete,
                        child: const Text('Tamamla'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildField(FormFieldSpec spec) {
    final readonly = spec.readonly || _form?.isOpen == false;
    if (spec.type == 'boolean') {
      return SwitchListTile(
        value: _values[spec.name] == true,
        onChanged: readonly
            ? null
            : (value) => setState(() => _values[spec.name] = value),
        title: Text(spec.label),
        contentPadding: EdgeInsets.zero,
      );
    }
    if (spec.type == 'selection') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _selections[spec.name]?.isEmpty ?? true
              ? null
              : _selections[spec.name],
          decoration: InputDecoration(labelText: spec.label),
          items: [
            for (final entry in spec.selection.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: readonly
              ? null
              : (value) => setState(() => _selections[spec.name] = value ?? ''),
        ),
      );
    }
    if (spec.isRelation) {
      final label = _relationLabel(_values[spec.name]);
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(spec.label),
        subtitle: Text(label.isEmpty ? '-' : label),
        trailing: Icon(readonly ? Icons.lock_outline : Icons.search, size: 16),
        onTap: readonly ? null : () => _pickMainRelation(spec),
      );
    }
    if (_isDate(spec)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: _controllers[spec.name],
          readOnly: true,
          onTap: readonly ? null : () => _pickDate(spec),
          decoration: InputDecoration(
            labelText: spec.label,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: _controllers[spec.name],
        readOnly: readonly,
        maxLines: spec.type == 'char' ? 1 : 4,
        keyboardType: spec.type == 'integer' || spec.type == 'float'
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: spec.label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  String _relationLabel(dynamic raw) {
    if (raw is Map) return '${raw['name'] ?? ''}';
    if (raw is List) {
      return raw
          .map((item) => item is Map ? '${item['name'] ?? ''}' : '$item')
          .where((text) => text.isNotEmpty)
          .join(', ');
    }
    return raw?.toString() ?? '';
  }

  Future<void> _pickMainRelation(FormFieldSpec spec) async {
    final picked = await _pickRelation(context, spec, widget.auth);
    if (picked == null || !mounted) return;
    setState(() {
      if (spec.type == 'many2many') {
        final current = _values[spec.name];
        final list = current is List
            ? List<dynamic>.from(current)
            : <dynamic>[];
        if (!list.any((item) => item is Map && item['id'] == picked['id'])) {
          list.add(picked);
        }
        _values[spec.name] = list;
      } else {
        _values[spec.name] = picked;
      }
    });
  }

  Future<void> _pickDate(FormFieldSpec spec) async {
    final initial =
        DateTime.tryParse(_controllers[spec.name]?.text ?? '') ??
        DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    final controller = _controllers[spec.name];
    if (picked == null || !mounted || controller == null) return;
    final day = picked.toIso8601String().substring(0, 10);
    setState(() {
      controller.text = spec.type == 'datetime' ? '$day 00:00:00' : day;
    });
  }

  Widget _buildLines(FormLines lines) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                'Satırlar',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: _form?.isOpen == false
                  ? null
                  : () => setState(() => _lines.add({})),
              icon: const Icon(Icons.add),
              label: const Text('Satır ekle'),
            ),
          ],
        ),
        for (var index = 0; index < _lines.length; index++)
          _LineCard(
            index: index,
            fields: lines.fields,
            record: _lines[index],
            readonly: _form?.isOpen == false,
            auth: widget.auth,
            onChanged: (name, value) =>
                setState(() => _lines[index][name] = value),
            onRemove: () => setState(() => _lines.removeAt(index)),
          ),
      ],
    );
  }

  Widget _signatureSummary(FormDetail form) {
    return Wrap(
      spacing: 8,
      children: [
        Chip(
          avatar: Icon(
            form.customerSigned ? Icons.check : Icons.close,
            size: 16,
          ),
          label: const Text('Müşteri imzası'),
        ),
        Chip(
          avatar: Icon(form.staffSigned ? Icons.check : Icons.close, size: 16),
          label: const Text('Personel imzası'),
        ),
      ],
    );
  }

  String _statusLabel(String status) => switch (status) {
    'new' => 'Yeni',
    'completed' => 'Tamamlandı',
    'done' => 'Kapandı',
    'cancel' => 'İptal',
    _ => status,
  };
}

class _LineCard extends StatelessWidget {
  const _LineCard({
    required this.index,
    required this.fields,
    required this.record,
    required this.readonly,
    required this.auth,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final List<FormFieldSpec> fields;
  final Map<String, dynamic> record;
  final bool readonly;
  final AuthController auth;
  final void Function(String name, dynamic value) onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Satır ${index + 1}')),
                if (!readonly)
                  IconButton(
                    tooltip: 'Sil',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: onRemove,
                  ),
              ],
            ),
            for (final spec in fields) _lineField(context, spec),
          ],
        ),
      ),
    );
  }

  Widget _lineField(BuildContext context, FormFieldSpec spec) {
    final value = record[spec.name];
    if (spec.isRelation) {
      final label = value is Map ? '${value['name']}' : (value ?? '');
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(spec.label),
        subtitle: Text(label.toString().isEmpty ? '-' : '$label'),
        trailing: readonly
            ? null
            : TextButton(
                onPressed: () async {
                  final picked = await _pickRelation(context, spec, auth);
                  if (picked != null) onChanged(spec.name, picked);
                },
                child: const Text('Seç'),
              ),
      );
    }
    if (spec.type == 'boolean') {
      return SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(spec.label),
        value: value == true,
        onChanged: readonly ? null : (next) => onChanged(spec.name, next),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextFormField(
        initialValue: plainText(value),
        readOnly: readonly,
        keyboardType: spec.type == 'integer' || spec.type == 'float'
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: spec.label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (text) => onChanged(
          spec.name,
          spec.type == 'integer' || spec.type == 'float'
              ? num.tryParse(text.replaceAll(',', '.'))
              : text,
        ),
      ),
    );
  }
}

Future<Map<String, dynamic>?> _pickRelation(
  BuildContext context,
  FormFieldSpec spec,
  AuthController auth,
) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (context) => _LookupDialog(spec: spec, auth: auth),
  );
}

class _LookupDialog extends StatefulWidget {
  const _LookupDialog({required this.spec, required this.auth});

  final FormFieldSpec spec;
  final AuthController auth;

  @override
  State<_LookupDialog> createState() => _LookupDialogState();
}

class _LookupDialogState extends State<_LookupDialog> {
  List<MapEntry<int, String>> _records = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  Future<void> _search(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final records = await widget.auth.lookup(
        widget.spec.relation ?? '',
        query,
      );
      if (!mounted) return;
      setState(() {
        _records = records;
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

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.spec.label),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(hintText: 'Ara'),
              onSubmitted: _search,
              onChanged: (value) {
                if (value.length >= 2 || value.isEmpty) _search(value);
              },
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              Expanded(child: Center(child: Text(_error!)))
            else
              Expanded(
                child: ListView(
                  children: [
                    for (final record in _records)
                      ListTile(
                        title: Text(record.value),
                        onTap: () =>
                            Navigator.of(context)
                                .pop({'id': record.key, 'name': record.value}),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Vazgeç'),
        ),
      ],
    );
  }
}

class _ConflictRow {
  const _ConflictRow({
    required this.name,
    required this.label,
    required this.mine,
    required this.office,
  });

  final String name;
  final String label;
  final String mine;
  final String office;
}

/// Issue #16: the office edited the record while the worker typed. One row
/// per field that actually differs, with a single tap choosing whose value
/// survives. Defaults to the worker's own input — the common case is that
/// the office touched something unrelated.
class _ConflictSheet extends StatefulWidget {
  const _ConflictSheet({required this.rows});

  final List<_ConflictRow> rows;

  @override
  State<_ConflictSheet> createState() => _ConflictSheetState();
}

class _ConflictSheetState extends State<_ConflictSheet> {
  /// Field names the worker chose to take from the office.
  final Set<String> _takeOffice = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.merge_type,
                    color: theme.colorScheme.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Ofisle çakışma',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Sen düzeltirken ofis kaydı değiştirmiş. Alan alan hangi '
                'değerin kalacağına karar ver.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final row in widget.rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(row.label, style: theme.textTheme.titleSmall),
                            _ValueChoice(
                              who: 'Benimki',
                              value: row.mine,
                              selected: !_takeOffice.contains(row.name),
                              onTap: () =>
                                  setState(() => _takeOffice.remove(row.name)),
                            ),
                            _ValueChoice(
                              who: 'Ofisinki',
                              value: row.office,
                              selected: _takeOffice.contains(row.name),
                              onTap: () =>
                                  setState(() => _takeOffice.add(row.name)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pop(Set<String>.from(_takeOffice)),
                child: const Text('Seçilenlerle kaydet'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ValueChoice extends StatelessWidget {
  const _ValueChoice({
    required this.who,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final String who;
  final String value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 4),
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        size: 20,
        color: selected ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text('$who: ${value.isEmpty ? '—' : value}'),
      onTap: onTap,
    );
  }
}

class _SignatureSheet extends StatefulWidget {
  const _SignatureSheet({required this.onSigned, this.staffName = ''});

  final Future<void> Function(String kind, String name, Uint8List image)
  onSigned;

  /// The signed-in worker's name, offered when he switches the pad to
  /// "Personel": nobody types their own name on a hot route.
  final String staffName;

  @override
  State<_SignatureSheet> createState() => _SignatureSheetState();
}

class _SignatureSheetState extends State<_SignatureSheet> {
  final _padKey = GlobalKey<SignaturePadState>();
  final _name = TextEditingController();
  String _kind = 'customer';
  Uint8List? _image;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('İmza', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'customer', label: Text('Müşteri')),
                ButtonSegment(value: 'staff', label: Text('Personel')),
              ],
              selected: {_kind},
              onSelectionChanged: (value) => setState(() {
                _kind = value.first;
                // Switching to the worker's own signature fills his name when
                // the box is still empty; the customer tab stays blank.
                if (_kind == 'staff' && _name.text.trim().isEmpty) {
                  _name.text = widget.staffName;
                }
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'İmzalayanın adı',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            SignaturePad(key: _padKey, onChanged: (image) => _image = image),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final name = _name.text.trim();
                      final image = _image;
                      if (name.isEmpty || image == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Ad ve imza gerekli.')),
                        );
                        return;
                      }
                      setState(() => _busy = true);
                      try {
                        await widget.onSigned(_kind, name, image);
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: Text(_busy ? 'Gönderiliyor…' : 'İmzayı kaydet'),
            ),
          ],
        ),
      ),
    );
  }
}
