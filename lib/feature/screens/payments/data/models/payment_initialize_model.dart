/// `POST /payments/initialize` → `data`.
class PaymentInitializeModel {
  const PaymentInitializeModel({
    required this.transactionId,
    required this.orderId,
    required this.hdfcOrderId,
    required this.amount,
    required this.gst,
    required this.convenienceFee,
    required this.totalPayable,
    required this.schemeName,
    required this.sdkPayload,
  });

  final String transactionId;
  final String orderId;
  final String hdfcOrderId;
  final num amount;
  final num gst;
  final num convenienceFee;
  final num totalPayable;
  final String schemeName;
  final Map<String, dynamic> sdkPayload;

  factory PaymentInitializeModel.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      throw const FormatException('Missing payment initialization data.');
    }

    final transactionId = json['transactionId']?.toString().trim() ?? '';
    final orderId =
        _optionalString(json['hdfcOrderId']) ??
        _optionalString(json['orderId']) ??
        '';
    final hdfcOrderId = orderId;
    final rawSdkPayload = json['sdkPayload'];
    final totalPayable = json['totalPayable'];
    if (transactionId.isEmpty ||
        orderId.isEmpty ||
        rawSdkPayload is! Map ||
        totalPayable is! num ||
        totalPayable <= 0) {
      throw const FormatException(
        'Payment initialization response is missing required HDFC payment data.',
      );
    }

    return PaymentInitializeModel(
      transactionId: transactionId,
      orderId: orderId,
      hdfcOrderId: hdfcOrderId,
      amount: (json['amount'] as num?) ?? 0,
      gst: (json['gst'] as num?) ?? 0,
      convenienceFee: (json['convenienceFee'] as num?) ?? 0,
      totalPayable: totalPayable,
      schemeName: json['schemeName'] as String? ?? '',
      sdkPayload: Map<String, dynamic>.from(rawSdkPayload),
    );
  }

  static String? _optionalString(dynamic value) {
    final result = value?.toString().trim();
    return result == null || result.isEmpty ? null : result;
  }
}
