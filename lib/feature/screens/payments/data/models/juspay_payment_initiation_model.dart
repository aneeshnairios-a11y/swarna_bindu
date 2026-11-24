class JuspayPaymentInitiationModel {
  const JuspayPaymentInitiationModel({
    required this.status,
    required this.id,
    required this.orderId,
    required this.paymentUrl,
  });

  final String status;
  final String id;
  final String orderId;
  final String paymentUrl;

  factory JuspayPaymentInitiationModel.fromJson(Map<String, dynamic> json) {
    final paymentLinks = json['payment_links'];
    if (paymentLinks is! Map<String, dynamic>) {
      throw const FormatException('Missing payment_links in Juspay response.');
    }

    final paymentUrl = _requiredString(paymentLinks, 'web');
    final uri = Uri.tryParse(paymentUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const FormatException('Invalid Juspay payment link.');
    }

    return JuspayPaymentInitiationModel(
      status: _requiredString(json, 'status'),
      id: _requiredString(json, 'id'),
      orderId: _requiredString(json, 'order_id'),
      paymentUrl: paymentUrl,
    );
  }

  static String _requiredString(Map<String, dynamic> json, String key) {
    final value = json[key]?.toString().trim();
    if (value == null || value.isEmpty) {
      throw FormatException('Missing "$key" in Juspay response.');
    }
    return value;
  }
}
