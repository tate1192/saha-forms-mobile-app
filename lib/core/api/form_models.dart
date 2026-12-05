/// One field as the server describes it: the app never hardcodes a field name.
class FormFieldSpec {
  const FormFieldSpec({
    required this.name,
    required this.label,
    required this.type,
    this.required = false,
    this.readonly = false,
    this.relation,
    this.selection = const {},
  });

  final String name;
  final String label;
  final String type;
  final bool required;
  final bool readonly;
  final String? relation;
  final Map<String, String> selection;

  bool get isRelation => type == 'many2one' || type == 'many2many';

  factory FormFieldSpec.fromJson(Map<String, dynamic> json) {
    final selection = <String, String>{};
    for (final item in (json['selection'] as List? ?? const [])) {
      final entry = (item as Map).cast<String, dynamic>();
      selection['${entry['value']}'] = '${entry['label']}';
    }
    return FormFieldSpec(
      name: json['name'] as String? ?? '',
      label: json['label'] as String? ?? '',
      type: json['type'] as String? ?? 'char',
      required: json['required'] as bool? ?? false,
      readonly: json['readonly'] as bool? ?? false,
      relation: json['relation'] as String?,
      selection: selection,
    );
  }
}

class FormLines {
  const FormLines({
    required this.field,
    required this.fields,
    required this.records,
  });

  final String field;
  final List<FormFieldSpec> fields;
  final List<Map<String, dynamic>> records;

  factory FormLines.fromJson(Map<String, dynamic> json) {
    return FormLines(
      field: json['field'] as String? ?? '',
      fields: (json['fields'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => FormFieldSpec.fromJson(item.cast<String, dynamic>()))
          .toList(),
      records: (json['records'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .toList(),
    );
  }
}

class FormDetail {
  const FormDetail({
    required this.id,
    required this.reference,
    required this.status,
    required this.serviceType,
    required this.signed,
    required this.customerSigned,
    required this.staffSigned,
    required this.fields,
    required this.values,
    this.lines,
    this.writeDate,
  });

  final int id;
  final String reference;
  final String status;
  final String serviceType;
  final bool signed;
  final bool customerSigned;
  final bool staffSigned;
  final List<FormFieldSpec> fields;
  final Map<String, dynamic> values;
  final FormLines? lines;

  /// Server `write_date`, kept raw so it round-trips as
  /// `X-Expected-Write-Date` on the next save/sign/complete.
  final String? writeDate;

  bool get isOpen => status == 'new' || status == 'completed';

  factory FormDetail.fromJson(Map<String, dynamic> json) {
    final lines = json['lines'] as Map?;
    return FormDetail(
      id: json['id'] as int? ?? 0,
      reference: json['reference'] as String? ?? '',
      status: json['status'] as String? ?? 'new',
      serviceType: json['service_type'] as String? ?? '',
      signed: json['signed'] as bool? ?? false,
      customerSigned: json['customer_signed'] as bool? ?? false,
      staffSigned: json['staff_signed'] as bool? ?? false,
      fields: (json['fields'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => FormFieldSpec.fromJson(item.cast<String, dynamic>()))
          .toList(),
      values: (json['values'] as Map?)?.cast<String, dynamic>() ?? const {},
      lines: lines == null
          ? null
          : FormLines.fromJson(lines.cast<String, dynamic>()),
      writeDate: json['write_date'] as String?,
    );
  }

  /// Swap just the optimistic-lock version (and status) after a 409 conflict:
  /// the office's record unlocks the retry while the worker's edited form —
  /// field specs, lines, typed values — stays untouched.
  FormDetail copyWith({String? writeDate, String? status}) {
    return FormDetail(
      id: id,
      reference: reference,
      status: status ?? this.status,
      serviceType: serviceType,
      signed: signed,
      customerSigned: customerSigned,
      staffSigned: staffSigned,
      fields: fields,
      values: values,
      lines: lines,
      writeDate: writeDate ?? this.writeDate,
    );
  }
}

class FormSummary {
  const FormSummary({
    required this.id,
    required this.reference,
    required this.status,
    required this.serviceType,
    required this.signed,
    this.writeDate,
  });

  final int id;
  final String reference;
  final String status;
  final String serviceType;
  final bool signed;
  final String? writeDate;

  factory FormSummary.fromJson(Map<String, dynamic> json) {
    return FormSummary(
      id: json['id'] as int? ?? 0,
      reference: json['reference'] as String? ?? '',
      status: json['status'] as String? ?? 'new',
      serviceType: json['service_type'] as String? ?? '',
      signed: json['signed'] as bool? ?? false,
      writeDate: json['write_date'] as String?,
    );
  }
}

/// Strips the paragraphs Odoo's html sanitizer adds, for display in a text box.
String plainText(dynamic value) {
  if (value == null || value == false) return '';
  var text = value.toString();
  text = text
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&');
  return text.trim();
}
