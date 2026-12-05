// Wire models for the `field_operation_mobile` API (`/api/mobile/v1`).

/// Odoo's `fields.Datetime.to_string` returns naive **UTC** values
/// (`"2026-12-05 09:00:00"`) without a `Z`. Parsing that as local time shifts
/// every displayed start/end by the device's UTC offset (3 hours in TR).
DateTime? parseServerDate(String? value) {
  if (value == null || value.isEmpty) return null;
  var iso = value.replaceFirst(' ', 'T');
  if (!RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(iso)) {
    iso = '${iso}Z';
  }
  return DateTime.tryParse(iso)?.toLocal();
}

class ApiUser {
  const ApiUser({
    required this.id,
    required this.name,
    required this.login,
    this.employeeId,
    this.role = 'worker',
  });

  final int id;
  final String name;
  final String login;
  final int? employeeId;
  final String role;

  factory ApiUser.fromJson(Map<String, dynamic> json) {
    return ApiUser(
      id: json['id'] as int? ?? 0,
      name: json['name'] as String? ?? '',
      login: json['login'] as String? ?? '',
      employeeId: json['employee_id'] as int?,
      role: json['role'] as String? ?? 'worker',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'login': login,
    'employee_id': employeeId,
    'role': role,
  };
}

class Session {
  const Session({
    required this.baseUrl,
    required this.accessToken,
    required this.refreshToken,
    required this.user,
    this.database = '',
  });

  final String baseUrl;
  final String accessToken;
  final String refreshToken;
  final ApiUser user;

  /// Odoo database the session was opened on (`X-Odoo-Database`). Empty when
  /// the server runs a single database and picks it itself.
  final String database;

  factory Session.fromJson(
    String baseUrl,
    Map<String, dynamic> json, {
    String database = '',
  }) {
    return Session(
      baseUrl: baseUrl,
      database: database,
      accessToken: json['access_token'] as String? ?? '',
      refreshToken: json['refresh_token'] as String? ?? '',
      user: ApiUser.fromJson(
        (json['user'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'base_url': baseUrl,
    'database': database,
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'user': user.toJson(),
  };

  factory Session.fromStored(Map<String, dynamic> json) {
    return Session.fromJson(
      json['base_url'] as String? ?? '',
      json,
      database: json['database'] as String? ?? '',
    );
  }
}

class JobCustomer {
  const JobCustomer({
    required this.name,
    required this.phone,
    required this.address,
  });

  final String name;
  final String phone;
  final String address;

  factory JobCustomer.fromJson(Map<String, dynamic> json) {
    return JobCustomer(
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      address: json['address'] as String? ?? '',
    );
  }
}

/// The site contact the worker actually meets: name, phone, e-mail. Older
/// payloads only had `customer.phone` (which is already the contact's number);
/// the dedicated block wins when the server sends one.
class JobContact {
  const JobContact({this.name = '', this.phone = '', this.email = ''});

  final String name;
  final String phone;
  final String email;

  bool get isEmpty => name.isEmpty && phone.isEmpty && email.isEmpty;

  factory JobContact.fromJson(Map<String, dynamic> json) {
    return JobContact(
      name: json['name'] as String? ?? '',
      phone: json['phone'] as String? ?? json['mobile'] as String? ?? '',
      email: json['email'] as String? ?? '',
    );
  }
}

String _joinNonEmpty(Iterable<Object?> parts) {
  return parts
      .map((part) => part?.toString().trim() ?? '')
      .where((part) => part.isNotEmpty)
      .join(', ');
}

double? _toDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

class Job {
  const Job({
    required this.id,
    required this.reference,
    required this.subject,
    required this.status,
    this.start,
    this.end,
    this.customer,
    this.teamName,
    this.description = '',
    this.solution = '',
    this.serviceType = '',
    this.signed = false,
    this.writeDate,
    this.contact,
    this.serviceAddress = '',
    this.latitude,
    this.longitude,
  });

  final int id;
  final String reference;
  final String subject;
  final String status;
  final DateTime? start;
  final DateTime? end;
  final JobCustomer? customer;
  final String? teamName;

  /// Server `write_date`, kept as the raw string so it can be sent back
  /// unchanged as `X-Expected-Write-Date` on the next write.
  final String? writeDate;

  /// Only the detail endpoint sends these; the list leaves them empty.
  final String description;
  final String solution;
  final String serviceType;
  final bool signed;

  /// The site contact person, when the server sends one (Odoo keeps
  /// `contact_id` apart from the customer partner).
  final JobContact? contact;

  /// Where the service happens: the dedicated `address` block when the server
  /// has one (the delivery address can differ from the customer's billing
  /// address), otherwise the customer's address. Never null so the card can
  /// simply check `isNotEmpty`.
  final String serviceAddress;

  /// Coordinates of the service address; navigation prefers them over the
  /// text search when the office has geocoded the location.
  final double? latitude;
  final double? longitude;

  /// The number to dial: the contact's phone first, the customer's as the
  /// fallback the older payloads rely on.
  String get callPhone => contact?.phone.isNotEmpty == true
      ? contact!.phone
      : customer?.phone ?? '';

  /// Where the worker navigates: the dedicated service address, or the
  /// customer's address when the older payloads only carry that.
  String get displayAddress =>
      serviceAddress.isNotEmpty ? serviceAddress : (customer?.address ?? '');

  factory Job.fromJson(Map<String, dynamic> json) {
    final customer = json['customer'] as Map?;
    final team = json['team'] as Map?;
    final address = (json['address'] as Map?)?.cast<String, dynamic>();
    final location = (json['location'] as Map?)?.cast<String, dynamic>();
    final contact = (json['contact'] as Map?)?.cast<String, dynamic>();
    // Service address: the structured block wins; a payload that only folds
    // the address into `customer` keeps working through the fallback.
    final serviceAddress = address == null
        ? (customer?['address'] as String? ?? '')
        : _joinNonEmpty([
            address['street'] ?? address['name'],
            address['district'],
            address['city'],
            address['zip'],
          ]);
    final latitude = _toDouble(address?['lat'] ?? location?['lat']);
    final longitude = _toDouble(address?['lng'] ?? location?['lng']);
    var jobContact = contact == null ? null : JobContact.fromJson(contact);
    if (jobContact != null &&
        jobContact.phone.isEmpty &&
        customer?['phone'] is String) {
      jobContact = JobContact(
        name: jobContact.name,
        phone: customer!['phone'] as String,
        email: jobContact.email,
      );
    }
    return Job(
      id: json['id'] as int? ?? 0,
      reference: json['reference'] as String? ?? '',
      subject: json['subject'] as String? ?? '',
      status: json['status'] as String? ?? 'draft',
      start: parseServerDate(json['start'] as String?),
      end: parseServerDate(json['end'] as String?),
      customer: customer == null
          ? null
          : JobCustomer.fromJson(customer.cast<String, dynamic>()),
      teamName: team == null ? null : team['name'] as String?,
      description: json['description'] as String? ?? '',
      solution: json['solution'] as String? ?? '',
      serviceType: json['type'] as String? ?? '',
      signed: json['signed'] as bool? ?? false,
      writeDate: json['write_date'] as String?,
      contact: jobContact,
      serviceAddress: serviceAddress,
      latitude: latitude,
      longitude: longitude,
    );
  }

  Job copyWith({String? status}) {
    return Job(
      id: id,
      reference: reference,
      subject: subject,
      status: status ?? this.status,
      start: start,
      end: end,
      customer: customer,
      teamName: teamName,
      description: description,
      solution: solution,
      serviceType: serviceType,
      signed: signed,
      writeDate: writeDate,
      contact: contact,
      serviceAddress: serviceAddress,
      latitude: latitude,
      longitude: longitude,
    );
  }

  bool get isClosed => status == 'done' || status == 'cancel';
}

class JobPage {
  const JobPage({
    required this.jobs,
    required this.total,
    required this.hasMore,
  });

  final List<Job> jobs;
  final int total;
  final bool hasMore;

  factory JobPage.fromJson(Map<String, dynamic> json) {
    final pagination =
        (json['pagination'] as Map?)?.cast<String, dynamic>() ?? const {};
    final jobs = (json['jobs'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Job.fromJson(item.cast<String, dynamic>()))
        .toList();
    return JobPage(
      jobs: jobs,
      total: pagination['total'] as int? ?? jobs.length,
      hasMore: pagination['has_more'] as bool? ?? false,
    );
  }
}
