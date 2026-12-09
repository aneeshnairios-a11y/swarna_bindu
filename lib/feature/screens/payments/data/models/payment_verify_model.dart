class PaymentDetailModel {
  const PaymentDetailModel({
    required this.transactionId,
    required this.invoiceNo,
    required this.orderId,
    required this.amountPaid,
    required this.goldGained,
    required this.paidAt,
    required this.paymentMethod,
    required this.status,
    required this.gatewayStatus,
  });

  final String transactionId;
  final String? invoiceNo;
  final String? orderId;
  final num amountPaid;
  final num goldGained;
  final String? paidAt;
  final String paymentMethod;
  final String status;
  final String? gatewayStatus;

  DateTime? get paidAtDateTime => paidAt == null ? null : DateTime.tryParse(paidAt!);

  factory PaymentDetailModel.fromJson(Map<String, dynamic> json) {
    final transactionId = json['transactionId']?.toString().trim() ?? '';
    final status = json['status']?.toString().trim() ?? '';
    final amountPaid = json['amountPaid'];
    if (transactionId.isEmpty ||
        status.isEmpty ||
        amountPaid is! num ||
        amountPaid <= 0) {
      throw const FormatException(
        'Verified payment response is missing transaction details.',
      );
    }

    return PaymentDetailModel(
      transactionId: transactionId,
      invoiceNo: json['invoiceNo'] as String?,
      orderId: json['orderId'] as String?,
      amountPaid: amountPaid,
      goldGained: (json['goldGained'] as num?) ?? 0,
      paidAt: json['paidAt'] as String?,
      paymentMethod: json['paymentMethod'] as String? ?? '',
      status: status,
      gatewayStatus: json['gatewayStatus'] as String?,
    );
  }
}

class VerifyUserSchemeModel {
  const VerifyUserSchemeModel({
    required this.id,
    required this.goldAccumulated,
    required this.totalPaid,
  });

  final String id;
  final num goldAccumulated;
  final num totalPaid;

  factory VerifyUserSchemeModel.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      throw const FormatException(
        'Successful verification response is missing scheme totals.',
      );
    }

    final id = json['id']?.toString().trim() ?? '';
    final goldAccumulated = json['goldAccumulated'];
    final totalPaid = json['totalPaid'];
    if (id.isEmpty || goldAccumulated is! num || totalPaid is! num) {
      throw const FormatException(
        'Successful verification response has invalid scheme totals.',
      );
    }

    return VerifyUserSchemeModel(
      id: id,
      goldAccumulated: goldAccumulated,
      totalPaid: totalPaid,
    );
  }
}

/// `POST /payments/verify` → `data`, for success, pending, or failure.
class PaymentVerifyModel {
  const PaymentVerifyModel({
    required this.status,
    required this.transactionId,
    required this.orderId,
    required this.gatewayStatus,
    this.payment,
    this.userScheme,
  });

  final String status;
  final String transactionId;
  final String orderId;
  final String? gatewayStatus;
  final PaymentDetailModel? payment;
  final VerifyUserSchemeModel? userScheme;

  factory PaymentVerifyModel.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      throw const FormatException('Missing payment verification data.');
    }

    final rawPayment = json['payment'];
    final paymentJson = rawPayment is Map<String, dynamic> ? rawPayment : null;
    final status =
        (paymentJson?['status'] ?? json['status'] ?? '').toString().toUpperCase();
    final rawUserScheme = json['userScheme'];
    final userSchemeJson =
        rawUserScheme is Map<String, dynamic> ? rawUserScheme : null;

    if (status == 'SUCCESSFUL') {
      if (paymentJson == null || userSchemeJson == null) {
        throw const FormatException(
          'Successful verification response is incomplete.',
        );
      }
      final payment = PaymentDetailModel.fromJson(paymentJson);
      if (payment.status.toUpperCase() != 'SUCCESSFUL') {
        throw const FormatException(
          'Verified payment status does not match the response.',
        );
      }
      return PaymentVerifyModel(
        status: status,
        transactionId: payment.transactionId,
        orderId: payment.orderId ?? '',
        gatewayStatus: payment.gatewayStatus,
        payment: payment,
        userScheme: VerifyUserSchemeModel.fromJson(userSchemeJson),
      );
    }

    if (status != 'PENDING' && status != 'FAILED') {
      throw FormatException('Unsupported payment status: $status');
    }

    return PaymentVerifyModel(
      status: status,
      transactionId: json['transactionId']?.toString() ?? '',
      orderId: json['orderId']?.toString() ?? '',
      gatewayStatus: json['gatewayStatus']?.toString(),
    );
  }

  bool get isSuccessful => status == 'SUCCESSFUL';
  bool get isPending => status == 'PENDING';
  bool get isFailed => status == 'FAILED';
}