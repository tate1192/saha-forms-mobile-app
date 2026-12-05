/// The forms-only queue: `/forms` and `/meta/forms-queue`.
///
/// The server module is `field_operation_forms_mobile`; it reuses the bearer
/// token and the form endpoints of `field_operation_mobile`, and adds this one
/// flat list so a form-only crew never has to pick a job first.
library;

/// One row of the queue: enough for the card, no line data.
class FormQueueItem {
  const FormQueueItem({
    required this.id,
    required this.reference,
    this.subject = '',
    this.status = 'new',
    this.serviceType = '',
    this.signed = false,
    this.customerName = '',
    this.customerPhone = '',
    this.city = '',
    this.operationSubject = '',
    this.startDate,
    this.endDate,
    this.writeDate,
  });

  final int id;
  final String reference;
  final String subject;
  final String status;
  final String serviceType;
  final bool signed;
  final String customerName;
  final String customerPhone;
  final String city;
  final String operationSubject;
  final String? startDate;
  final String? endDate;
  final String? writeDate;

  bool get isOpen => status == 'new';

  static String _text(dynamic value) => value is String ? value : '';

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? value.cast<String, dynamic>() : const {};

  factory FormQueueItem.fromJson(Map<String, dynamic> json) {
    final customer = _map(json['customer']);
    final operation = _map(json['operation']);
    final address = _map(json['address']);
    return FormQueueItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      reference: _text(json['reference']),
      subject: _text(json['subject']),
      status: _text(json['status']).isEmpty ? 'new' : _text(json['status']),
      serviceType: _text(json['service_type']),
      signed: json['signed'] == true,
      customerName: _text(customer['name']),
      customerPhone: _text(customer['phone']),
      city: _text(address['city']).isEmpty
          ? _text(customer['city'])
          : _text(address['city']),
      operationSubject: _text(operation['subject']),
      startDate: json['start_date'] is String
          ? json['start_date'] as String
          : null,
      endDate: json['end_date'] is String ? json['end_date'] as String : null,
      writeDate: json['write_date'] is String
          ? json['write_date'] as String
          : null,
    );
  }
}

/// One page of the queue plus the totals the badges need.
class FormsQueuePage {
  const FormsQueuePage({
    this.forms = const [],
    this.total = 0,
    this.counts = const {},
    this.hasMore = false,
    this.offset = 0,
  });

  final List<FormQueueItem> forms;
  final int total;

  /// Status name -> how many forms the worker has in that status.
  final Map<String, int> counts;
  final bool hasMore;
  final int offset;

  int countOf(String status) => counts[status] ?? 0;

  factory FormsQueuePage.fromJson(Map<String, dynamic> json) {
    final rawCounts = json['counts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      rawCounts.forEach((key, value) {
        if (value is num) {
          counts['$key'] = value.toInt();
        }
      });
    }
    return FormsQueuePage(
      forms: (json['forms'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => FormQueueItem.fromJson(item.cast<String, dynamic>()))
          .toList(),
      total: (json['total'] as num?)?.toInt() ?? 0,
      counts: counts,
      hasMore: json['has_more'] == true,
      offset: (json['offset'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Implemented by [MobileApi] when the server module is installed.
///
/// Kept as its own interface so a client that only speaks the job API does not
/// have to pretend it can list forms, and so older fakes in tests keep working.
abstract class FormsQueueApi {
  Future<FormsQueuePage> formsQueue({
    required String token,
    String status = 'new,completed',
    String query = '',
    int limit = 30,
    int offset = 0,
    bool mine = true,
  });
}

/// The server does not have `field_operation_forms_mobile` installed.
class FormsQueueUnavailable implements Exception {
  const FormsQueueUnavailable();

  @override
  String toString() =>
      'Sunucuda form kuyruğu modülü yok (field_operation_forms_mobile).';
}
