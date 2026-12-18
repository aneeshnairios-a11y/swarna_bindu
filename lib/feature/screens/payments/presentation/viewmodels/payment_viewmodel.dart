import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:swarna_bindu/core/network/api_endpoints.dart';

import '../../data/models/payment_dues_model.dart';
import '../../data/models/payment_initialize_model.dart';
import '../../data/models/payment_verify_model.dart';
import '../../data/repository/payments_repository.dart';

enum PaymentMethod { upi, card, netBanking, other }

enum PaymentStatus { idle, processing, pending, success, failure }

enum PaymentFlowStep { scheme, installment, processing, success }

enum InstallmentType { currentMonth, pendingDues, advancePayment }

extension InstallmentTypeX on InstallmentType {
  /// String sent as `installmentType` to POST /payments/initialize.
  String get apiValue => switch (this) {
    InstallmentType.currentMonth => 'CURRENT_MONTH',
    InstallmentType.pendingDues => 'PENDING_DUES',
    InstallmentType.advancePayment => 'ADVANCE_PAYMENT',
  };
}

extension PaymentMethodX on PaymentMethod {
  String get apiLabel => switch (this) {
    PaymentMethod.upi => 'UPI',
    PaymentMethod.card => 'Card',
    PaymentMethod.netBanking => 'Net Banking',
    PaymentMethod.other => 'HDFC SmartGateway',
  };
}

enum DuesLoadStatus { idle, loading, loaded, error }

/// Kept for compatibility with any existing navigation/routes that still
/// reference a standalone receipt shape (e.g. RouteName.paymentSuccess).
/// Not used by the real checkout flow below — see PaymentVerifyModel.
class PaymentReceipt {
  const PaymentReceipt({
    required this.enrollmentId,
    required this.amount,
    required this.transactionId,
    required this.method,
    this.orderId,
    this.hdfcOrderId,
  });

  final String enrollmentId;
  final double amount;
  final String transactionId;
  final PaymentMethod method;
  final String? orderId;
  final String? hdfcOrderId;

  String? get effectiveOrderId => hdfcOrderId ?? orderId;
}

class PaymentState {
  const PaymentState({
    this.method = PaymentMethod.other,
    this.status = PaymentStatus.idle,
    this.errorMessage,
    this.transactionId,
    this.step = PaymentFlowStep.scheme,
    this.installmentType = InstallmentType.currentMonth,
    this.testAmountOverride,
    this.userSchemeId,
    this.duesStatus = DuesLoadStatus.idle,
    this.dues,
    this.duesErrorMessage,
    this.initializeResult,
    this.verifyResult,
  });

  final PaymentMethod method;
  final PaymentStatus status;
  final String? errorMessage;
  final String? transactionId;
  final PaymentFlowStep step;
  final InstallmentType installmentType;
  final num? testAmountOverride;

  /// The scheme this checkout session is for (route's enrollmentId is
  /// treated as the userSchemeId — see CheckoutScreen).
  final String? userSchemeId;

  final DuesLoadStatus duesStatus;
  final PaymentDuesModel? dues;
  final String? duesErrorMessage;

  final PaymentInitializeModel? initializeResult;
  final PaymentVerifyModel? verifyResult;

  bool get isProcessing => status == PaymentStatus.processing;
  bool get isPending => status == PaymentStatus.pending;
  bool get isSuccessful => status == PaymentStatus.success;
  bool get isFailed => status == PaymentStatus.failure;
  bool get isDuesLoading => duesStatus == DuesLoadStatus.loading;
  bool get isDuesError => duesStatus == DuesLoadStatus.error;

  /// The specific scheme's due info, resolved once dues + userSchemeId are
  /// both available.
  DueSchemeModel? get selectedScheme {
    final id = userSchemeId;
    if (dues == null || id == null) return null;
    return dues!.schemeById(id);
  }

  bool get hasPendingDues => selectedScheme?.hasPendingDues ?? false;

  /// The amount to charge for the currently-selected installment type.
  num get selectedAmount {
    if (EnvConfig.hdfcUatAmountOverrideEnabled &&
        testAmountOverride != null) {
      return testAmountOverride!;
    }
    final scheme = selectedScheme;
    if (scheme == null) return 0;
    return switch (installmentType) {
      InstallmentType.currentMonth => scheme.monthlyInvestment,
      InstallmentType.pendingDues => scheme.pendingAmount,
      InstallmentType.advancePayment => scheme.advanceAmount,
    };
  }

  PaymentState copyWith({
    PaymentMethod? method,
    PaymentStatus? status,
    String? errorMessage,
    String? transactionId,
    PaymentFlowStep? step,
    InstallmentType? installmentType,
    num? testAmountOverride,
    String? userSchemeId,
    DuesLoadStatus? duesStatus,
    PaymentDuesModel? dues,
    String? duesErrorMessage,
    PaymentInitializeModel? initializeResult,
    PaymentVerifyModel? verifyResult,
    bool clearError = false,
    bool clearTestAmountOverride = false,
    bool clearTransactionId = false,
    bool clearInitializeResult = false,
    bool clearVerifyResult = false,
  }) {
    return PaymentState(
      method: method ?? this.method,
      status: status ?? this.status,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
      transactionId: clearTransactionId
          ? null
          : transactionId ?? this.transactionId,
      step: step ?? this.step,
      installmentType: installmentType ?? this.installmentType,
      testAmountOverride: clearTestAmountOverride
          ? null
          : testAmountOverride ?? this.testAmountOverride,
      userSchemeId: userSchemeId ?? this.userSchemeId,
      duesStatus: duesStatus ?? this.duesStatus,
      dues: dues ?? this.dues,
      duesErrorMessage: duesErrorMessage,
      initializeResult: clearInitializeResult
          ? null
          : initializeResult ?? this.initializeResult,
      verifyResult: clearVerifyResult
          ? null
          : verifyResult ?? this.verifyResult,
    );
  }
}

class PaymentNotifier extends Notifier<PaymentState> {
  @override
  PaymentState build() => const PaymentState();

  void selectInstallment(InstallmentType type) {
    state = state.copyWith(installmentType: type);
  }

  void selectScheme(String userSchemeId) {
    state = state.copyWith(userSchemeId: userSchemeId);
  }

  void selectTestAmount(num amount) {
    if (!EnvConfig.hdfcUatAmountOverrideEnabled) {
      throw StateError(
        'Test payment amounts are available only in the HDFC UAT build.',
      );
    }
    if (amount <= 0) {
      throw ArgumentError.value(amount, 'amount', 'Must be greater than zero.');
    }
    state = state.copyWith(testAmountOverride: amount);
  }

  void clearTestAmountOverride() {
    state = state.copyWith(clearTestAmountOverride: true);
  }

  void goTo(PaymentFlowStep step) => state = state.copyWith(step: step);

  void goBack() {
    final previous = switch (state.step) {
      PaymentFlowStep.scheme => PaymentFlowStep.scheme,
      PaymentFlowStep.installment => PaymentFlowStep.scheme,
      PaymentFlowStep.processing || PaymentFlowStep.success =>
        PaymentFlowStep.installment,
    };
    state = state.copyWith(step: previous);
  }

  /// Call once when the checkout flow opens for a given scheme
  /// (userSchemeId comes from the route's enrollmentId param).
  Future<void> loadDues(String userSchemeId) async {
    state = state.copyWith(
      userSchemeId: userSchemeId,
      duesStatus: DuesLoadStatus.loading,
      duesErrorMessage: null,
    );

    final result = await ref.read(paymentsRepositoryProvider).getDues();
    if (!ref.mounted) return;

    result.when(
      success: (data) {
        state = state.copyWith(dues: data, duesStatus: DuesLoadStatus.loaded);
      },
      failure: (e) {
        state = state.copyWith(duesStatus: DuesLoadStatus.error, duesErrorMessage: e.message);
      },
    );
  }

  Future<void> retryLoadDues() {
    final id = state.userSchemeId;
    if (id == null) return Future.value();
    return loadDues(id);
  }

  void beginPayment() {
    state = state.copyWith(
      status: PaymentStatus.processing,
      step: PaymentFlowStep.installment,
      clearError: true,
      clearTransactionId: true,
      clearInitializeResult: true,
      clearVerifyResult: true,
    );
  }

  void setInitialized(PaymentInitializeModel data) {
    state = state.copyWith(
      initializeResult: data,
      transactionId: data.transactionId,
    );
  }

  void beginVerification() {
    state = state.copyWith(
      status: PaymentStatus.processing,
      clearError: true,
    );
  }

  void setPending({String? message}) {
    state = state.copyWith(
      status: PaymentStatus.pending,
      step: PaymentFlowStep.processing,
      errorMessage: message,
    );
  }

  void setVerified(PaymentVerifyModel data) {
    state = state.copyWith(
      status: PaymentStatus.success,
      step: PaymentFlowStep.success,
      verifyResult: data,
      transactionId: data.transactionId,
      clearError: true,
    );
  }

  void setFailure(String message) {
    state = state.copyWith(
      status: PaymentStatus.failure,
      step: PaymentFlowStep.processing,
      errorMessage: message,
    );
  }

  void cancelPayment() {
    state = state.copyWith(
      status: PaymentStatus.idle,
      step: PaymentFlowStep.installment,
      clearError: true,
    );
  }

  void retryPayment() {
    state = state.copyWith(
      status: PaymentStatus.idle,
      step: PaymentFlowStep.installment,
      clearError: true,
    );
  }

  void reset() => state = const PaymentState();
}

final paymentProvider =
NotifierProvider.autoDispose<PaymentNotifier, PaymentState>(
  PaymentNotifier.new,
);
