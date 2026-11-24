import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:swarna_bindu/core/constants/image_string/image_strings.dart';
import 'package:swarna_bindu/core/formatter/app_formatters.dart';
import 'package:swarna_bindu/core/theme/app_colors.dart';
import 'package:swarna_bindu/core/theme/app_spacing.dart';
import 'package:swarna_bindu/core/theme/app_typography.dart';
import 'package:swarna_bindu/feature/global_widgets/common_button.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/screens/payment_failure_screen.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/screens/payment_gateway_webview.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/screens/payment_success_screen.dart';
import 'package:swarna_bindu/feature/screens/profile/presentation/viewmodels/profile_viewmodel.dart';
import '../../data/models/payment_dues_model.dart';
import '../viewmodels/payment_viewmodel.dart';

/// Complete five-step payment flow opened by the Payments landing page.
/// `enrollmentId` (route param) is treated as the `userSchemeId` for the
/// /payments/dues lookup and the /payments/initialize + /verify calls.
class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key, required this.enrollmentId});

  final String enrollmentId;

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  bool _isStartingJuspayPayment = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(paymentProvider.notifier).loadDues(widget.enrollmentId),
    );
  }

  Future<void> _startJuspayPayment() async {
    if (_isStartingJuspayPayment) return;
    _isStartingJuspayPayment = true;

    try {
      await _runJuspayPayment();
    } finally {
      _isStartingJuspayPayment = false;
    }
  }

  Future<void> _runJuspayPayment() async {
    final juspayNotifier = ref.read(juspayPaymentProvider.notifier);
    juspayNotifier.reset();

    final paymentState = ref.read(paymentProvider);
    final amount = paymentState.selectedAmount;
    if (amount <= 0) {
      _showPaymentMessage('The payment amount must be greater than zero.');
      return;
    }

    final customer = await _loadCustomerDetails();
    if (!mounted || customer == null) return;

    await juspayNotifier.initiatePayment(
      amount: amount.toStringAsFixed(2),
      customerName: customer.name,
      customerPhone: customer.phone,
    );

    if (!mounted) return;

    final initiation = ref.read(juspayPaymentProvider).initiation;
    if (initiation == null) {
      final errorMessage = ref.read(juspayPaymentProvider).errorMessage;
      _showPaymentMessage(
        errorMessage ?? 'Unable to start payment. Please try again.',
      );
      return;
    }

    final callbackUri = await Navigator.of(context).push<Uri>(
      MaterialPageRoute(
        builder: (_) => PaymentGatewayWebView(
          paymentUrl: initiation.paymentUrl,
        ),
      ),
    );

    if (!mounted || callbackUri == null) return;

    await juspayNotifier.checkOrderStatus(initiation.orderId);

    if (!mounted) return;

    _showPaymentResult(
      ref.read(juspayPaymentProvider),
      initiation.orderId,
    );
  }

  Future<({String name, String phone})?> _loadCustomerDetails() async {
    var profileState = ref.read(profileProvider);
    if (!profileState.hasData) {
      await ref.read(profileProvider.notifier).load();
      if (!mounted) return null;
      profileState = ref.read(profileProvider);
    }

    final profile = profileState.data?.profile;
    if (profile == null) {
      _showPaymentMessage(
        profileState.errorMessage ??
            'Unable to load your profile details for payment.',
      );
      return null;
    }

    final digits = profile.mobileNumber.replaceAll(RegExp(r'\D'), '');
    final phone = switch (digits.length) {
      10 => digits,
      12 when digits.startsWith('91') => digits.substring(2),
      _ => null,
    };
    if (phone == null) {
      _showPaymentMessage(
        'Add a valid 10-digit mobile number to your profile before paying.',
      );
      return null;
    }

    return (
      name: profile.personalInfo.fullName ?? 'Customer',
      phone: phone,
    );
  }

  void _showPaymentMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showPaymentResult(JuspayPaymentState juspayState, String orderId) {
    final orderStatus = juspayState.orderStatus;
    if (juspayState.isSuccess && orderStatus != null) {
      final receipt = PaymentReceipt(
        enrollmentId: widget.enrollmentId,
        amount: orderStatus.amount.toDouble(),
        transactionId: orderStatus.orderId,
        method: ref.read(paymentProvider).method,
      );

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PaymentSuccessScreen(receipt: receipt),
        ),
      );

      return;
    }

    _showPaymentFailure(
      orderId: orderStatus?.orderId ?? orderId,
      amount: orderStatus?.amount ?? ref.read(paymentProvider).selectedAmount,
      message:
          juspayState.errorMessage ?? 'Your payment could not be completed.',
    );
  }

  void _showPaymentFailure({
    required String orderId,
    num? amount,
    required String message,
  }) {
    final failureAmount = amount ?? ref.read(paymentProvider).selectedAmount;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PaymentFailureScreen(
          orderId: orderId,
          amount: failureAmount,
          message: message,
          enrollmentId: widget.enrollmentId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep the auto-disposed status provider alive while this route awaits
    // the payment WebView callback.
    ref.watch(juspayPaymentProvider);
    ref.watch(profileProvider);
    final state = ref.watch(paymentProvider);

    if (state.isDuesLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (state.isDuesError || state.dues == null) {
      return _DuesErrorScaffold(
        message:
            state.duesErrorMessage ??
            'Unable to load scheme details. Please try again.',
        onRetry: () => ref.read(paymentProvider.notifier).retryLoadDues(),
        onBack: () => context.pop(),
      );
    }

    if (state.selectedScheme == null) {
      return _DuesErrorScaffold(
        message: 'This scheme could not be found.',
        onRetry: () => ref.read(paymentProvider.notifier).retryLoadDues(),
        onBack: () => context.pop(),
      );
    }

    return switch (state.step) {
      PaymentFlowStep.scheme => _SchemeStep(
        onContinue: () => ref
            .read(paymentProvider.notifier)
            .goTo(PaymentFlowStep.installment),
        onBack: () => context.pop(),
      ),
      PaymentFlowStep.installment => _InstallmentStep(
        onBack: () => ref.read(paymentProvider.notifier).goBack(),
        onContinue: () =>
            ref.read(paymentProvider.notifier).goTo(PaymentFlowStep.payment),
      ),
      PaymentFlowStep.payment => _MethodStep(
        onBack: () => ref.read(paymentProvider.notifier).goBack(),
        onPay: _startJuspayPayment,
      ),

      PaymentFlowStep.processing => _ProcessingStep(
        onRetry: () => ref.read(paymentProvider.notifier).retryPayment(),
        onPayAgain: () => ref.read(paymentProvider.notifier).pay(),
      ),
      PaymentFlowStep.success => _SuccessStep(onBack: () => context.pop()),
    };
  }
}

class _DuesErrorScaffold extends StatelessWidget {
  const _DuesErrorScaffold({
    required this.message,
    required this.onRetry,
    required this.onBack,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = isDark
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: onBack,
                    icon: Icon(Icons.arrow_back, color: primaryTextColor),
                  ),
                  Text(
                    'Payment',
                    style: AppTypography.headingSM(color: primaryTextColor),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: AppTypography.bodySmall(
                          color: secondaryTextColor,
                        ),
                      ),
                      SizedBox(height: AppSpacing.md),
                      OutlinedButton(
                        onPressed: onRetry,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlowScaffold extends StatelessWidget {
  const _FlowScaffold({
    required this.title,
    required this.onBack,
    required this.body,
    this.bottom,
  });
  final String title;
  final VoidCallback onBack;
  final Widget body;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = isDark
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: onBack,
                    icon: Icon(Icons.arrow_back, color: primaryTextColor),
                  ),
                  Text(
                    title,
                    style: AppTypography.headingSM(color: primaryTextColor),
                  ),
                ],
              ),
            ),
            Expanded(child: body),
            if (bottom != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: bottom!,
              ),
          ],
        ),
      ),
    );
  }
}

class _SchemeStep extends ConsumerWidget {
  const _SchemeStep({required this.onContinue, required this.onBack});
  final VoidCallback onContinue;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final scheme = ref.watch(paymentProvider.select((s) => s.selectedScheme))!;
    return _FlowScaffold(
      title: 'Select Scheme',
      onBack: onBack,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          0,
        ),
        children: [
          _DueStrip(scheme: scheme),
          SizedBox(height: AppSpacing.lg),
          Text(
            'Your Active Schemes',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          _DetailedSchemeCard(scheme: scheme, selected: true),
          SizedBox(height: AppSpacing.lg),
          _TestAmountSelector(schemeAmount: scheme.nextDueAmount),
        ],
      ),
      bottom: AppButton(
        text: 'Continue',
        onPressed: onContinue,
        backgroundColor: AppColors.maroonDark,
      ),
    );
  }
}

class _TestAmountSelector extends ConsumerStatefulWidget {
  const _TestAmountSelector({required this.schemeAmount});

  final num schemeAmount;

  @override
  ConsumerState<_TestAmountSelector> createState() =>
      _TestAmountSelectorState();
}

class _TestAmountSelectorState extends ConsumerState<_TestAmountSelector> {
  static const _presetAmounts = [1, 5, 10, 50];

  final _customAmountController = TextEditingController();
  String? _inputError;

  @override
  void initState() {
    super.initState();
    final selectedAmount = ref.read(paymentProvider).testAmountOverride;
    if (selectedAmount != null && !_presetAmounts.contains(selectedAmount)) {
      _customAmountController.text = selectedAmount.toString();
    }
  }

  @override
  void dispose() {
    _customAmountController.dispose();
    super.dispose();
  }

  void _onCustomAmountChanged(String value) {
    final notifier = ref.read(paymentProvider.notifier);
    if (value.isEmpty) {
      setState(() => _inputError = null);
      notifier.clearTestAmountOverride();
      return;
    }

    final amount = num.tryParse(value);
    if (amount == null || amount <= 0) {
      setState(() => _inputError = 'Enter an amount greater than zero.');
      notifier.clearTestAmountOverride();
      return;
    }

    setState(() => _inputError = null);
    notifier.selectTestAmount(amount);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark
        ? AppColors.surfaceDark
        : AppColors.surfaceLight;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;
    final primaryTextColor = isDark
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = isDark
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final testAmount = ref.watch(
      paymentProvider.select((state) => state.testAmountOverride),
    );
    final displayedAmount = testAmount ?? widget.schemeAmount;

    return Container(
      padding: EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Text(
          //   'Test Payment Amount',
          //   style: AppTypography.sectionTitleSM(color: primaryTextColor),
          // ),
          // SizedBox(height: AppSpacing.xs),
          Text(
            'Choose a preset or enter a custom amount to pay.',
            style: AppTypography.bodyXSmall(color: secondaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              final itemWidth = (constraints.maxWidth - (spacing * 3)) / 4;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: _presetAmounts.map((amount) {
                  final isSelected = testAmount == amount;

                  return SizedBox(
                    width: itemWidth,
                    child: ChoiceChip(
                      label: Center(
                        child: Text(
                          '₹$amount',
                          style: AppTypography.labelMedium(
                            color: isSelected
                                ? AppColors.textOnGold
                                : primaryTextColor,
                          ),
                        ),
                      ),
                      selected: isSelected,
                      showCheckmark: false,
                      selectedColor: AppColors.primaryGold,
                      backgroundColor: backgroundColor,
                      side: BorderSide(
                        color: isSelected ? AppColors.primaryGold : borderColor,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      onSelected: (_) {
                        _customAmountController.clear();
                        setState(() => _inputError = null);
                        ref
                            .read(paymentProvider.notifier)
                            .selectTestAmount(amount);
                      },
                    ),
                  );
                }).toList(),
              );
            },
          ),
          SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _customAmountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            onChanged: _onCustomAmountChanged,
            decoration: InputDecoration(
              prefixText: '₹ ',
              labelText: 'Custom amount',
              hintText: 'For example, 2.50',
              errorText: _inputError,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                _customAmountController.clear();
                setState(() => _inputError = null);
                ref.read(paymentProvider.notifier).clearTestAmountOverride();
              },
              child: const Text('Use scheme amount'),
            ),
          ),
          Text(
            'Amount to pay: ${AppFormatters.currencyDecimal(displayedAmount)}',
            style: AppTypography.labelMedium(color: primaryTextColor),
          ),
        ],
      ),
    );
  }
}

class _InstallmentStep extends ConsumerWidget {
  const _InstallmentStep({required this.onBack, required this.onContinue});
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final selected = ref.watch(
      paymentProvider.select((v) => v.installmentType),
    );
    final testAmountOverride = ref.watch(
      paymentProvider.select((v) => v.testAmountOverride),
    );
    final scheme = ref.watch(paymentProvider.select((v) => v.selectedScheme))!;

    return _FlowScaffold(
      title: 'Select Installment',
      onBack: onBack,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          0,
        ),
        children: [
          _CompactSchemeCard(scheme: scheme),
          SizedBox(height: AppSpacing.lg),
          Text(
            'Select Installment Type',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          _InstallmentTile(
            type: InstallmentType.currentMonth,
            selected: selected == InstallmentType.currentMonth,
            icon: Icons.calendar_month_outlined,
            title: 'Current Month Installment',
            subtitle: 'Pay your current installment',
            amount: AppFormatters.currencyDecimal(scheme.nextDueAmount),
          ),
          if (scheme.hasPendingDues) ...[
            SizedBox(height: AppSpacing.sm),
            _InstallmentTile(
              type: InstallmentType.pendingDues,
              selected: selected == InstallmentType.pendingDues,
              icon: Icons.calendar_month_outlined,
              title: 'Pending Dues',
              subtitle: 'Clear your pending installments',
              amount: AppFormatters.currencyDecimal(scheme.pendingAmount),
              detail: '${scheme.pendingDuesCount} Dues     Total Amount',
            ),
          ],
          SizedBox(height: AppSpacing.sm),
          _InstallmentTile(
            type: InstallmentType.advancePayment,
            selected: selected == InstallmentType.advancePayment,
            icon: Icons.calendar_month_outlined,
            title: 'Advance Payment',
            subtitle: 'Advance for upcoming installments',
            amount: AppFormatters.currencyDecimal(scheme.advanceAmount),
            detail: '${DueSchemeModel.advanceMonths} Months     Total Amount',
          ),
          SizedBox(height: AppSpacing.sm),
          const _NoteCard(),
          SizedBox(height: AppSpacing.sm),
          _PaymentSummary(
            type: selected,
            scheme: scheme,
            testAmountOverride: testAmountOverride,
          ),
        ],
      ),
      bottom: AppButton(
        text: 'Continue',
        onPressed: onContinue,
        backgroundColor: AppColors.maroonDark,
      ),
    );
  }
}

class _MethodStep extends ConsumerWidget {
  const _MethodStep({required this.onBack, required this.onPay});
  final VoidCallback onBack;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final selected = ref.watch(paymentProvider.select((v) => v.method));
    final scheme = ref.watch(paymentProvider.select((v) => v.selectedScheme))!;

    return _FlowScaffold(
      title: 'Select Payment',
      onBack: onBack,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          0,
        ),
        children: [
          _CompactSchemeCard(scheme: scheme),
          SizedBox(height: AppSpacing.lg),
          Text(
            'Recommended for You',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          _PaymentTile(
            method: PaymentMethod.upi,
            selected: selected == PaymentMethod.upi,
            icon: Icons.account_balance_wallet_outlined,
            iconColor: const Color(0xFF377B44),
            title: 'Pay using UPI',
            subtitle: 'Instant payment using your UPI app',
            highlighted: selected == PaymentMethod.upi,
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'Card',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          _PaymentTile(
            method: PaymentMethod.card,
            selected: selected == PaymentMethod.card,
            icon: Icons.credit_card_outlined,
            iconColor: const Color(0xFFAF7608),
            title: 'Debit/Credit Card',
            subtitle: 'Pay using your saved debit card',
            highlighted: selected == PaymentMethod.card,
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'Other Payment Options',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          _PaymentTile(
            method: PaymentMethod.netBanking,
            selected: selected == PaymentMethod.netBanking,
            icon: Icons.account_balance_outlined,
            iconColor: const Color(0xFF2175B2),
            title: 'Net Banking',
            subtitle: 'Pay using net banking',
            highlighted: selected == PaymentMethod.netBanking,
          ),
        ],
      ),
      bottom: _PayBar(onPay: onPay),
    );
  }
}

class _ProcessingStep extends ConsumerWidget {
  const _ProcessingStep({required this.onRetry, required this.onPayAgain});
  final VoidCallback onRetry;
  final VoidCallback onPayAgain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final state = ref.watch(paymentProvider);
    final scheme = state.selectedScheme;

    if (state.isFailed) {
      return _FlowScaffold(
        title: 'Payment Failed',
        onBack: onRetry,
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          children: [
            const SizedBox(height: 15),
            Center(
              child: Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.errorRedLight,
                ),
                child: const Icon(
                  Icons.close_rounded,
                  color: AppColors.errorRed,
                  size: 46,
                ),
              ),
            ),
            SizedBox(height: AppSpacing.xl),
            Text(
              'Your Payment Could Not Be Processed',
              style: AppTypography.sectionTitleSM(color: primaryTextColor),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 5),
            Text(
              state.errorMessage ?? 'Something went wrong. Please try again.',
              style: AppTypography.bodyXSmall(
                color: secondaryTextColor,
              ).copyWith(fontSize: 10),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        bottom: AppButton(
          text: 'Try Again',
          onPressed: onPayAgain,
          backgroundColor: AppColors.maroonDark,
        ),
      );
    }

    return _FlowScaffold(
      title: 'Processing Payment',
      onBack: () {},
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xl,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        children: [
          const SizedBox(height: 15),
          Center(
            child: Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFF0B63A), width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x22E8B03B),
                    blurRadius: 20,
                    spreadRadius: 7,
                  ),
                ],
              ),
              child: const Icon(
                Icons.currency_rupee_rounded,
                color: Color(0xFFD5950B),
                size: 46,
              ),
            ),
          ),
          SizedBox(height: AppSpacing.xl),
          Text(
            'Your Payment Is Being Processed',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 5),
          Text(
            'Please Wait While We Confirm Your Payment.\nThis Will Only Take A Few Seconds.',
            style: AppTypography.bodyXSmall(
              color: secondaryTextColor,
            ).copyWith(fontSize: 10),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: AppSpacing.lg),
          const _ProgressTrack(),
          SizedBox(height: AppSpacing.xl),
          if (scheme != null) _TransactionCard(scheme: scheme, state: state),
          SizedBox(height: AppSpacing.sm),
          const _SecureProcessingCard(),
        ],
      ),
    );
  }
}

class _SuccessStep extends ConsumerWidget {
  const _SuccessStep({required this.onBack});
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final state = ref.watch(paymentProvider);
    final scheme = state.selectedScheme;
    final payment = state.verifyResult?.payment;

    return _FlowScaffold(
      title: 'Payment Successful',
      onBack: onBack,
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          60,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        children: [
          Text(
            'Payment Successful',
            style: AppTypography.headingSM(color: primaryTextColor),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 5),
          Text(
            'Your Payment Has Been Received Successfully.\nThank You For Your Payment.',
            style: AppTypography.bodyXSmall(
              color: secondaryTextColor,
            ).copyWith(fontSize: 10),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: AppSpacing.lg),
          _SuccessNotice(amount: payment?.amountPaid ?? 0),
          SizedBox(height: AppSpacing.lg),
          if (scheme != null) _TransactionCard(scheme: scheme, state: state),
          if (payment != null && payment.goldGained > 0) ...[
            SizedBox(height: AppSpacing.sm),
            _GoldGainedCard(goldGained: payment.goldGained),
          ],
        ],
      ),
      bottom: AppButton(
        text: 'Back',
        onPressed: onBack,
        backgroundColor: AppColors.maroonDark,
      ),
    );
  }
}

class _DueStrip extends StatelessWidget {
  const _DueStrip({required this.scheme});
  final DueSchemeModel scheme;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final accentColor = darkMode
        ? AppColors.primaryGoldDark
        : AppColors.primaryGoldLight;
    final borderColor = darkMode ? AppColors.borderDark : AppColors.borderLight;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: accentColor.withOpacity(0.1),
            child: Icon(
              Icons.calendar_month_outlined,
              color: accentColor,
            ),
          ),
          SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Next Due Amount',
                  style: AppTypography.bodyXSmall(
                    color: secondaryTextColor,
                  ).copyWith(fontSize: 10),
                ),
                Text(
                  AppFormatters.currencyDecimal(scheme.nextDueAmount),
                  style: AppTypography.sectionTitleSM(color: primaryTextColor),
                ),
              ],
            ),
          ),
          Container(width: 1, height: 24, color: AppColors.borderStrongLight),
          SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Due Date',
                  style: AppTypography.bodyXSmall(
                    color: secondaryTextColor,
                  ).copyWith(fontSize: 10),
                ),
                Text(
                  scheme.nextDueDateTime == null
                      ? '—'
                      : AppFormatters.date(scheme.nextDueDateTime!),
                  style: AppTypography.sectionTitleSM(color: primaryTextColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailedSchemeCard extends StatelessWidget {
  const _DetailedSchemeCard({required this.scheme, required this.selected});
  final DueSchemeModel scheme;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final accentColor = darkMode
        ? AppColors.primaryGoldDark
        : AppColors.primaryGoldLight;
    final borderColor = darkMode ? AppColors.borderDark : AppColors.borderLight;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected ? const Color(0xFFC58C27) : borderColor,
        ),
        boxShadow: const [BoxShadow(color: Color(0x15000000), blurRadius: 5)],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Radio<bool>(value: true, groupValue: selected, onChanged: (_) {}),
          const _GoldThumbnail(),
          SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        scheme.schemeName,
                        style: AppTypography.sectionTitleSM(
                          color: Colors.black,
                        ),
                      ),
                    ),
                    _StatusBadge(status: scheme.status),
                  ],
                ),
                Text(
                  '${scheme.paidInstallments} of ${scheme.totalInstallments} installments paid',
                  style: AppTypography.bodyXSmall(
                    color: AppColors.mutedGray,
                  ).copyWith(fontSize: 10),
                ),
                const Divider(),
                _SchemeMeta(scheme: scheme),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactSchemeCard extends StatelessWidget {
  const _CompactSchemeCard({required this.scheme});
  final DueSchemeModel scheme;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [BoxShadow(color: Color(0x15000000), blurRadius: 5)],
      ),
      child: Row(
        children: [
          const _GoldThumbnail(small: true),
          SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        scheme.schemeName,
                        style: AppTypography.sectionTitleSM(
                          color: primaryTextColor,
                        ),
                      ),
                    ),
                    _StatusBadge(status: scheme.status),
                  ],
                ),
                SizedBox(height: AppSpacing.xs),
                _SchemeMeta(scheme: scheme),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final badgeColor = darkMode
        ? const Color(0xFFDDF6E4)
        : const Color(0xFFDDF6E4);
    final textColor = darkMode
        ? const Color(0xFF258B44)
        : const Color(0xFF258B44);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Text(
        status,
        style: AppTypography.bodyXSmall(
          color: textColor,
        ).copyWith(fontSize: 10),
      ),
    );
  }
}

class _GoldThumbnail extends StatelessWidget {
  const _GoldThumbnail({this.small = false});
  final bool small;
  @override
  Widget build(BuildContext context) => Container(
    width: small ? 64 : 66,
    height: small ? 58 : 66,
    decoration: BoxDecoration(
      color: AppColors.darkNavy,
      borderRadius: BorderRadius.circular(8),
      image: DecorationImage(
        image: AssetImage(AppAssetImage.jewellery),
        fit: BoxFit.cover,
      ),
    ),
  );
}

class _SchemeMeta extends StatelessWidget {
  const _SchemeMeta({required this.scheme});
  final DueSchemeModel scheme;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: _Meta(
          label: 'Monthly Investment',
          value: AppFormatters.currencyDecimal(scheme.monthlyInvestment),
        ),
      ),
      Container(width: 1, height: 24, color: AppColors.borderLight),
      SizedBox(width: AppSpacing.sm),
      Expanded(
        child: _Meta(
          label: 'Pending Dues',
          value: scheme.hasPendingDues
              ? '${scheme.pendingDuesCount} (${AppFormatters.currency(scheme.pendingAmount)})'
              : 'None',
        ),
      ),
    ],
  );
}

class _Meta extends StatelessWidget {
  const _Meta({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.bodyXSmall(
            color: secondaryTextColor,
          ).copyWith(fontSize: 9),
        ),
        Text(value, style: AppTypography.labelMedium(color: primaryTextColor)),
      ],
    );
  }
}

class _InstallmentTile extends ConsumerWidget {
  const _InstallmentTile({
    required this.type,
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.amount,
    this.detail,
  });
  final InstallmentType type;
  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final String amount;
  final String? detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return InkWell(
      onTap: () => ref.read(paymentProvider.notifier).selectInstallment(type),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? const Color(0xFFD19A3D) : AppColors.borderLight,
          ),
          boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 5)],
        ),
        child: Row(
          children: [
            Radio<InstallmentType>(
              value: type,
              groupValue: ref.watch(
                paymentProvider.select((v) => v.installmentType),
              ),
              onChanged: (v) {
                if (v != null)
                  ref.read(paymentProvider.notifier).selectInstallment(v);
              },
              activeColor: const Color(0xFFD09116),
            ),
            CircleAvatar(
              radius: 21,
              backgroundColor: selected
                  ? const Color(0xFFFFF1D9)
                  : const Color(0xFFFFE8EC),
              child: Icon(
                icon,
                color: selected
                    ? const Color(0xFFD38A18)
                    : const Color(0xFFFA5265),
              ),
            ),
            SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.labelMedium(color: primaryTextColor),
                  ),
                  Text(
                    subtitle,
                    style: AppTypography.bodyXSmall(
                      color: secondaryTextColor,
                    ).copyWith(fontSize: 10),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style: AppTypography.bodyXSmall(
                        color: type == InstallmentType.pendingDues
                            ? Colors.red
                            : const Color(0xFF7E3DD7),
                      ).copyWith(fontSize: 10),
                    ),
                ],
              ),
            ),
            SizedBox(width: AppSpacing.sm),
            Text(
              amount,
              style: AppTypography.labelMedium(
                color: selected ? const Color(0xFF248A47) : primaryTextColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaymentSummary extends StatelessWidget {
  const _PaymentSummary({
    required this.type,
    required this.scheme,
    this.testAmountOverride,
  });
  final InstallmentType type;
  final DueSchemeModel scheme;
  final num? testAmountOverride;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final borderColor = darkMode ? AppColors.borderDark : AppColors.borderLight;

    final installmentAmount = switch (type) {
      InstallmentType.currentMonth => scheme.nextDueAmount,
      InstallmentType.pendingDues => scheme.pendingAmount,
      InstallmentType.advancePayment => scheme.advanceAmount,
    };
    final amount = testAmountOverride ?? installmentAmount;
    final label = switch (type) {
      InstallmentType.currentMonth => 'Current Month',
      InstallmentType.pendingDues => 'Pending Dues',
      InstallmentType.advancePayment => 'Advance',
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Payment Summary',
                style: AppTypography.sectionTitleSM(color: primaryTextColor),
              ),
              Text(
                label,
                style: AppTypography.labelSmall(color: const Color(0xFF258B44)),
              ),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          _TotalRow(
            testAmountOverride == null ? 'Installment Amount' : 'Amount to pay',
            AppFormatters.currencyDecimal(amount),
          ),
          _TotalRow('Convenience Fee', AppFormatters.currency(0)),
          _TotalRow('GST (0%)', AppFormatters.currency(0)),
          const Divider(),
          _TotalRow(
            'Total Payable',
            AppFormatters.currencyDecimal(amount),
            prominent: true,
          ),
        ],
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow(this.label, this.value, {this.prominent = false});
  final String label;
  final String value;
  final bool prominent;
  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppTypography.bodyXSmall(
              color: prominent ? primaryTextColor : secondaryTextColor,
            ),
          ),
          Text(
            value,
            style: AppTypography.labelMedium(
              color: prominent ? const Color(0xFFD08112) : primaryTextColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard();
  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border.all(color: AppColors.goldBorderLight),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info, color: Color(0xFFD69B2D)),
          SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Note',
                  style: AppTypography.labelMedium(color: primaryTextColor),
                ),
                Text(
                  'Your payment will be adjusted to the oldest pending installment first.\nAny advance amount will be adjusted to upcoming installments.',
                  style: AppTypography.bodyXSmall(
                    color: AppColors.mutedGray,
                  ).copyWith(fontSize: 9),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentTile extends ConsumerWidget {
  const _PaymentTile({
    required this.method,
    required this.selected,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.highlighted = false,
  });
  final PaymentMethod method;
  final bool selected;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool highlighted;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = darkMode
        ? AppColors.backgroundDark
        : AppColors.backgroundLight;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    final borderColor = darkMode ? AppColors.borderDark : AppColors.borderLight;
    return InkWell(
      onTap: () => ref.read(paymentProvider.notifier).selectMethod(method),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: highlighted ? const Color(0xFF75AC79) : borderColor,
          ),
          boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 4)],
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: iconColor.withValues(alpha: .12),
              child: Icon(icon, color: iconColor),
            ),
            SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.labelMedium(color: primaryTextColor),
                  ),
                  Text(
                    subtitle,
                    style: AppTypography.bodyXSmall(
                      color: secondaryTextColor,
                    ).copyWith(fontSize: 10),
                  ),
                ],
              ),
            ),
            Radio<PaymentMethod>(
              value: method,
              groupValue: ref.watch(paymentProvider.select((v) => v.method)),
              onChanged: (v) {
                if (v != null)
                  ref.read(paymentProvider.notifier).selectMethod(v);
              },
              activeColor: const Color(0xFF28884B),
            ),
          ],
        ),
      ),
    );
  }
}

class _PayBar extends ConsumerWidget {
  const _PayBar({required this.onPay});
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final amount = ref.watch(paymentProvider.select((v) => v.selectedAmount));
    final isProcessing =
        ref.watch(paymentProvider.select((v) => v.isProcessing)) ||
        ref.watch(juspayPaymentProvider.select((v) => v.isLoading)) ||
        ref.watch(profileProvider.select((v) => v.isLoading));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.maroonDark,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Amount Payable',
                  style: AppTypography.bodyXSmall(
                    color: Colors.white,
                  ).copyWith(fontSize: 10),
                ),
                Text(
                  AppFormatters.currencyDecimal(amount),
                  style: AppTypography.sectionTitleSM(color: Colors.white),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 150,
            child: FilledButton(
              onPressed: isProcessing ? null : onPay,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF7B4E0B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
              child: isProcessing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text('Pay ${AppFormatters.currency(amount)}'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressTrack extends StatelessWidget {
  const _ProgressTrack();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          const CircleAvatar(
            radius: 10,
            backgroundColor: Color(0xFFE3B13B),
            child: Icon(Icons.check, color: Colors.white, size: 14),
          ),
          const Expanded(child: Divider(color: Color(0xFFE3B13B))),
          const CircleAvatar(
            radius: 10,
            backgroundColor: Colors.white,
            child: Icon(Icons.more_horiz, color: Color(0xFFE3B13B), size: 17),
          ),
          const Expanded(child: Divider(color: AppColors.borderStrongLight)),
          const CircleAvatar(
            radius: 10,
            backgroundColor: Colors.white,
            child: Icon(
              Icons.circle_outlined,
              color: AppColors.borderStrongLight,
              size: 17,
            ),
          ),
        ],
      ),
      const SizedBox(height: 5),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Payment Initiated',
            style: AppTypography.bodyXSmall(
              color: Colors.black,
            ).copyWith(fontSize: 9),
          ),
          Text(
            'Processing...',
            style: AppTypography.bodyXSmall(
              color: const Color(0xFFD19115),
            ).copyWith(fontSize: 9),
          ),
          Text(
            'Payment Successful',
            style: AppTypography.bodyXSmall(
              color: AppColors.mutedGray,
            ).copyWith(fontSize: 9),
          ),
        ],
      ),
    ],
  );
}

class _TransactionCard extends StatelessWidget {
  const _TransactionCard({required this.scheme, required this.state});
  final DueSchemeModel scheme;
  final PaymentState state;

  @override
  Widget build(BuildContext context) {
    final payment = state.verifyResult?.payment;
    final txnId = payment?.transactionId ?? state.transactionId ?? '—';
    final method = payment?.paymentMethod ?? state.method.apiLabel;
    final paidAt = payment?.paidAtDateTime;
    final amount = payment?.amountPaid ?? state.selectedAmount;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [BoxShadow(color: Color(0x18000000), blurRadius: 7)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Transaction Summary',
            style: AppTypography.sectionTitleSM(color: Colors.black),
          ),
          SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              const _GoldThumbnail(small: true),
              SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      scheme.schemeName,
                      style: AppTypography.labelMedium(color: Colors.black),
                    ),
                    _StatusBadge(status: scheme.status),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: _Meta(
                  label: 'Installment Type',
                  value: switch (state.installmentType) {
                    InstallmentType.currentMonth => 'Current Month',
                    InstallmentType.pendingDues => 'Pending Dues',
                    InstallmentType.advancePayment => 'Advance',
                  },
                ),
              ),
              Container(width: 1, height: 24, color: AppColors.borderLight),
              SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _Meta(
                  label: 'Amount',
                  value: AppFormatters.currencyDecimal(amount),
                ),
              ),
            ],
          ),
          const Divider(),
          _TransactionRow('Transaction ID', txnId),
          _TransactionRow('Payment Method', method),
          _TransactionRow(
            'Date & Time',
            paidAt == null ? '—' : AppFormatters.dateTime(paidAt),
          ),
        ],
      ),
    );
  }
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: AppTypography.bodyXSmall(
            color: AppColors.mutedGray,
          ).copyWith(fontSize: 10),
        ),
        Text(
          value,
          style: AppTypography.bodyXSmall(
            color: Colors.black,
          ).copyWith(fontSize: 10, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class _SecureProcessingCard extends StatelessWidget {
  const _SecureProcessingCard();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF4E7),
      border: Border.all(color: const Color(0xFFF5E1C6)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        const CircleAvatar(
          radius: 17,
          backgroundColor: AppColors.maroonDark,
          child: Icon(
            Icons.verified_user_outlined,
            size: 19,
            color: AppColors.primaryGoldLight,
          ),
        ),
        SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Safe & Secure',
                style: AppTypography.labelMedium(color: Colors.black),
              ),
              Text(
                'Your payment is secure. Please do not press back\nor close the app while we process your payment.',
                style: AppTypography.bodyXSmall(
                  color: AppColors.mutedGray,
                ).copyWith(fontSize: 9),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SuccessNotice extends StatelessWidget {
  const _SuccessNotice({required this.amount});
  final num amount;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F6F1),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.check_circle, color: Color(0xFF338D4B)),
        SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            'Payment of ${AppFormatters.currency(amount)} has been successfully processed.\nA confirmation has been sent to your registered mobile number and email ID.',
            style: AppTypography.bodyXSmall(
              color: AppColors.textSecondaryLight,
            ).copyWith(fontSize: 9),
          ),
        ),
      ],
    ),
  );
}

class _GoldGainedCard extends StatelessWidget {
  const _GoldGainedCard({required this.goldGained});
  final num goldGained;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.goldSurfaceLight,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        const Icon(
          Icons.workspace_premium_outlined,
          color: AppColors.primaryGoldDark,
        ),
        SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Gold Credited',
                style: AppTypography.labelMedium(color: Colors.black),
              ),
              Text(
                AppFormatters.goldWeight(goldGained.toDouble()),
                style: AppTypography.goldAmountSM(),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
