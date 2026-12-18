class PaymentDetailModel {
  const PaymentDetailModel({
    required this.transactionId,
    required this.invoiceNo,
    required this.orderId,
    this.hdfcOrderId,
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
  final String? hdfcOrderId;
  final num amountPaid;
  final num goldGained;
  final String? paidAt;
  final String paymentMethod;
  final String status;
  final String? gatewayStatus;

  String? get effectiveOrderId => hdfcOrderId ?? orderId;

  DateTime? get paidAtDateTime =>
      paidAt == null ? null : DateTime.tryParse(paidAt!);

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
      orderId: _optionalString(json['orderId']),
      hdfcOrderId: _optionalString(json['hdfcOrderId']),
      amountPaid: amountPaid,
      goldGained: (json['goldGained'] as num?) ?? 0,
      paidAt: json['paidAt'] as String?,
      paymentMethod: json['paymentMethod'] as String? ?? '',
      status: status,
      gatewayStatus: json['gatewayStatus'] as String?,
    );
  }

  static String? _optionalString(dynamic value) {
    final result = value?.toString().trim();
    return result == null || result.isEmpty ? null : result;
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
    this.alreadyProcessed = false,
    this.payment,
    this.userScheme,
  });

  final String status;
  final String transactionId;
  final String orderId;
  final String? gatewayStatus;
  final bool alreadyProcessed;
  final PaymentDetailModel? payment;
  final VerifyUserSchemeModel? userScheme;

  factory PaymentVerifyModel.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      throw const FormatException('Missing payment verification data.');
    }

    final rawData = json['data'];
    final payload = rawData is Map<String, dynamic>
        ? <String, dynamic>{...json, ...rawData}
        : json;
    final errorCode = payload['errorCode']?.toString().toUpperCase() ?? '';
    final rawPayment = payload['payment'];
    final paymentJson = rawPayment is Map<String, dynamic> ? rawPayment : null;
    final rawUserScheme = payload['userScheme'];
    final userSchemeJson =
        rawUserScheme is Map<String, dynamic> ? rawUserScheme : null;
    final rawStatus =
        (paymentJson?['status'] ??
                payload['status'] ??
                paymentJson?['gatewayStatus'] ??
                payload['gatewayStatus'] ??
                '')
            .toString()
            .toUpperCase();
    final isSuccessfulStatus =
        rawStatus == 'SUCCESSFUL' || rawStatus == 'CHARGED';
    final isSuccessful =
        isSuccessfulStatus ||
        (payload['success'] == true &&
            paymentJson != null &&
            userSchemeJson != null);

    if (isSuccessful) {
      if (paymentJson == null || userSchemeJson == null) {
        throw const FormatException(
          'Successful verification response is incomplete.',
        );
      }
      final payment = PaymentDetailModel.fromJson(paymentJson);
      if (payment.status.toUpperCase() != 'SUCCESSFUL' &&
          payment.status.toUpperCase() != 'CHARGED') {
        throw const FormatException(
          'Verified payment status does not match the response.',
        );
      }
      return PaymentVerifyModel(
        status: 'SUCCESSFUL',
        transactionId: payment.transactionId,
        orderId: payment.orderId ?? '',
        gatewayStatus: payment.gatewayStatus,
        alreadyProcessed: payload['alreadyProcessed'] == true,
        payment: payment,
        userScheme: VerifyUserSchemeModel.fromJson(userSchemeJson),
      );
    }

    final pendingStatuses = {
      'NEW',
      'PENDING',
      'PENDING_VBV',
      'AUTHORIZING',
      'STARTED',
    };
    final isPending =
        errorCode == 'PAYMENT_PENDING' || pendingStatuses.contains(rawStatus);
    final isFailed =
        errorCode == 'PAYMENT_FAILED' ||
        errorCode == 'PAYMENT_TAMPERED' ||
        rawStatus == 'FAILED';
    if (!isPending && !isFailed) {
      throw FormatException('Unsupported payment status: $rawStatus');
    }

    return PaymentVerifyModel(
      status: isPending ? 'PENDING' : 'FAILED',
      transactionId:
          paymentJson?['transactionId']?.toString() ??
          payload['transactionId']?.toString() ??
          '',
      orderId:
          paymentJson?['orderId']?.toString() ??
          payload['orderId']?.toString() ??
          '',
      gatewayStatus:
          paymentJson?['gatewayStatus']?.toString() ??
          payload['gatewayStatus']?.toString(),
      alreadyProcessed: payload['alreadyProcessed'] == true,
    );
  }

  bool get isSuccessful => status == 'SUCCESSFUL';
  bool get isPending => status == 'PENDING';
  bool get isFailed => status == 'FAILED';
}
