import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:swarna_bindu/core/constants/image_string/image_strings.dart';
import 'package:swarna_bindu/core/formatter/app_formatters.dart';
import 'package:swarna_bindu/core/network/api_endpoints.dart';
import 'package:swarna_bindu/core/theme/app_colors.dart';
import 'package:swarna_bindu/core/theme/app_spacing.dart';
import 'package:swarna_bindu/core/theme/app_typography.dart';
import 'package:swarna_bindu/feature/global_widgets/common_button.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_initialize_model.dart';
import 'package:swarna_bindu/feature/screens/payments/data/repository/payments_repository.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/screens/hypercheckout_payment_screen.dart';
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
  bool _isStartingPayment = false;
  bool _isCheckingPayment = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(paymentProvider.notifier).loadDues(widget.enrollmentId),
    );
  }

  Future<void> _startHyperCheckout() async {
    if (_isStartingPayment) return;
    _isStartingPayment = true;

    try {
      await _runHyperCheckout();
    } finally {
      _isStartingPayment = false;
    }
  }

  Future<void> _runHyperCheckout() async {
    final paymentState = ref.read(paymentProvider);
    final amount = paymentState.selectedAmount;
    if (amount <= 0) {
      _showPaymentMessage('The payment amount must be greater than zero.');
      return;
    }

    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => null,
    };
    if (platform == null) {
      _showPaymentMessage('Payments are only available on Android and iOS.');
      return;
    }

    final notifier = ref.read(paymentProvider.notifier);
    final userSchemeId = paymentState.userSchemeId;
    if (userSchemeId == null || userSchemeId.isEmpty) {
      notifier.setFailure('Scheme details not found. Please try again.');
      return;
    }

    notifier.beginPayment();
    final initializeResult = await ref
        .read(paymentsRepositoryProvider)
        .initializePayment(
          userSchemeId: userSchemeId,
          installmentType: paymentState.installmentType.apiValue,
          amount: amount,
          platform: platform,
        );
    if (!mounted) return;

    PaymentInitializeModel? initialization;
    initializeResult.when(
      success: (data) {
        initialization = data;
        notifier.setInitialized(data);
      },
      failure: (error) => notifier.setFailure(error.message),
    );
    if (initialization == null) return;

    final sdkResult = await Navigator.of(context).push<HyperCheckoutResult>(
      MaterialPageRoute(
        builder: (_) => HyperCheckoutPaymentScreen(
          sdkPayload: initialization!.sdkPayload,
        ),
      ),
    );

    if (!mounted) return;
    if (sdkResult == null || sdkResult.isUserBackPressed) {
      notifier.cancelPayment();
      return;
    }

    await _verifyPayment(initialization!.orderId, pollPending: true);
  }

  void _showPaymentMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _verifyPayment(
    String identifier, {
    required bool pollPending,
    bool useStatusEndpoint = false,
  }) async {
    if (_isCheckingPayment) return;
    _isCheckingPayment = true;

    try {
      final notifier = ref.read(paymentProvider.notifier);
      notifier.beginVerification();
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      var isInitialCheck = !useStatusEndpoint;
      final repository = ref.read(paymentsRepositoryProvider);

      while (true) {
        final result = isInitialCheck
            ? await repository.verifyPayment(orderId: identifier)
            : await repository.getPaymentStatus(identifier);
        isInitialCheck = false;
        if (!mounted) return;

        var isPending = false;
        var isTerminal = false;

        result.when(
          success: (verification) {
            if (verification.isSuccessful) {
              notifier.setVerified(verification);
              isTerminal = true;
            } else if (verification.isFailed) {
              notifier.setFailure('Payment failed. Please try again.');
              isTerminal = true;
            } else {
              notifier.setPending(
                message:
                    'The bank is still confirming your payment. Please wait.',
              );
              isPending = true;
            }
          },
          failure: (error) {
            if (error.errorCode == 'PAYMENT_FAILED' ||
                error.errorCode == 'PAYMENT_TAMPERED') {
              notifier.setFailure(error.message);
              isTerminal = true;
            } else if (error.errorCode == 'PAYMENT_PENDING') {
              notifier.setPending(message: error.message);
              isPending = true;
            } else {
              notifier.setPending(
                message:
                    'We could not confirm the payment yet. Please check again shortly.',
              );
              isPending = true;
            }
          },
        );

        if (isTerminal || !isPending || !pollPending) return;

        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) return;
        final jitteredDelay = Duration(seconds: 13 + Random().nextInt(5));
        await Future<void>.delayed(
          jitteredDelay < remaining ? jitteredDelay : remaining,
        );
        if (!mounted || !DateTime.now().isBefore(deadline)) return;
      }
    } finally {
      _isCheckingPayment = false;
    }
  }

  void _checkPaymentStatus() {
    final state = ref.read(paymentProvider);
    final identifier = state.initializeResult?.orderId ?? state.transactionId;
    if (identifier != null && identifier.isNotEmpty) {
      _verifyPayment(
        identifier,
        pollPending: false,
        useStatusEndpoint: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
        onBack: state.isProcessing
            ? null
            : () => ref.read(paymentProvider.notifier).goBack(),
        onPay: _startHyperCheckout,
      ),

      PaymentFlowStep.processing => _ProcessingStep(
        onRetry: () {
          if (ref.read(paymentProvider).isPending) {
            ref.read(paymentProvider.notifier).goBack();
          } else {
            ref.read(paymentProvider.notifier).retryPayment();
          }
        },
        onPayAgain: _startHyperCheckout,
        onCheckStatus: _checkPaymentStatus,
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
  final VoidCallback? onBack;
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
                  if (onBack != null)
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
    final state = ref.watch(paymentProvider);
    final scheme = state.selectedScheme!;
    final schemes = state.dues!.schemes.where((item) => item.isPayable);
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
            'Your Active & Overdue Schemes',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
          ),
          SizedBox(height: AppSpacing.sm),
          ...schemes.map(
            (item) => Padding(
              padding: EdgeInsets.only(bottom: AppSpacing.sm),
              child: _DetailedSchemeCard(
                scheme: item,
                selected: item.userSchemeId == state.userSchemeId,
                onTap: () => ref
                    .read(paymentProvider.notifier)
                    .selectScheme(item.userSchemeId),
              ),
            ),
          ),
          SizedBox(height: AppSpacing.lg),
          if (EnvConfig.hdfcUatAmountOverrideEnabled)
            _TestAmountSelector(schemeAmount: scheme.monthlyInvestment),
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
  const _InstallmentStep({required this.onBack, required this.onPay});
  final VoidCallback? onBack;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final selected = ref.watch(
      paymentProvider.select((v) => v.installmentType),
    );
    final testAmountOverride = EnvConfig.hdfcUatAmountOverrideEnabled
        ? ref.watch(paymentProvider.select((v) => v.testAmountOverride))
        : null;
    final scheme = ref.watch(paymentProvider.select((v) => v.selectedScheme))!;
    num displayedAmount(InstallmentType type, num schemeAmount) =>
        selected == type && testAmountOverride != null
        ? testAmountOverride
        : schemeAmount;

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
            amount: AppFormatters.currencyDecimal(
              displayedAmount(
                InstallmentType.currentMonth,
                scheme.monthlyInvestment,
              ),
            ),
          ),
          if (scheme.hasPendingDues) ...[
            SizedBox(height: AppSpacing.sm),
            _InstallmentTile(
              type: InstallmentType.pendingDues,
              selected: selected == InstallmentType.pendingDues,
              icon: Icons.calendar_month_outlined,
              title: 'Pending Dues',
              subtitle: 'Clear your pending installments',
              amount: AppFormatters.currencyDecimal(
                displayedAmount(
                  InstallmentType.pendingDues,
                  scheme.pendingAmount,
                ),
              ),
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
            amount: AppFormatters.currencyDecimal(
              displayedAmount(
                InstallmentType.advancePayment,
                scheme.advanceAmount,
              ),
            ),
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
      bottom: _PayBar(onPay: onPay),
    );
  }
}

class _ProcessingStep extends ConsumerWidget {
  const _ProcessingStep({
    required this.onRetry,
    required this.onPayAgain,
    required this.onCheckStatus,
  });
  final VoidCallback onRetry;
  final VoidCallback onPayAgain;
  final VoidCallback onCheckStatus;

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

    if (state.isPending) {
      return _FlowScaffold(
        title: 'Payment Pending',
       onBack: () => context.pop(),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          children: [
            const SizedBox(height: 15),
            const Center(
              child: Icon(
                Icons.hourglass_top_rounded,
                color: Color(0xFFD5950B),
                size: 72,
              ),
            ),
            SizedBox(height: AppSpacing.xl),
            Text(
              'Your Payment Is Still Being Confirmed',
              style: AppTypography.sectionTitleSM(color: primaryTextColor),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: AppSpacing.sm),
            Text(
              state.errorMessage ??
                  'Please check the payment status again shortly.',
              style: AppTypography.bodySmall(color: secondaryTextColor),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: AppSpacing.md),
            Text(
              'Do not make another payment while this one is pending.',
              style: AppTypography.labelMedium(color: primaryTextColor),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: AppSpacing.xl),
            if (scheme != null) _TransactionCard(scheme: scheme, state: state),
          ],
        ),
        bottom: AppButton(
          text: 'Check Status',
          onPressed: onCheckStatus,
          backgroundColor: AppColors.maroonDark,
        ),
      );
    }

    return _FlowScaffold(
      title: 'Checking Payment',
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
            'Checking Your Payment Status',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 5),
          Text(
            'Please wait while we confirm your payment with the bank.',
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
  const _DetailedSchemeCard({
    required this.scheme,
    required this.selected,
    required this.onTap,
  });
  final DueSchemeModel scheme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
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
            Radio<bool>(
              value: true,
              groupValue: selected,
              onChanged: (value) {
                if (value == true) onTap();
              },
            ),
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
                            color: primaryTextColor,
                          ),
                        ),
                      ),
                      _StatusBadge(status: scheme.status),
                    ],
                  ),
                  Text(
                    '${scheme.paidInstallments} of ${scheme.totalInstallments} installments paid',
                    style: AppTypography.bodyXSmall(
                      color: secondaryTextColor,
                    ).copyWith(fontSize: 10),
                  ),
                  const Divider(),
                  _SchemeMeta(scheme: scheme),
                ],
              ),
            ),
          ],
        ),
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
      InstallmentType.currentMonth => scheme.monthlyInvestment,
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

class _PayBar extends ConsumerWidget {
  const _PayBar({required this.onPay});
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final amount = ref.watch(paymentProvider.select((v) => v.selectedAmount));
    final isProcessing = ref.watch(
      paymentProvider.select((v) => v.isProcessing),
    );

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
    final payment = state.verifyResult?.payment;
    final txnId = payment?.transactionId ?? state.transactionId ?? '—';
    final orderId =
        payment?.effectiveOrderId ??
        state.initializeResult?.hdfcOrderId ??
        state.initializeResult?.orderId ??
        state.verifyResult?.orderId;
    final method = payment?.paymentMethod ?? state.method.apiLabel;
    final paidAt = payment?.paidAtDateTime;
    final amount = payment?.amountPaid ?? state.selectedAmount;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [BoxShadow(color: Color(0x18000000), blurRadius: 7)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Transaction Summary',
            style: AppTypography.sectionTitleSM(color: primaryTextColor),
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
                      style: AppTypography.labelMedium(color: primaryTextColor),
                    ),
                    _StatusBadge(status: scheme.status),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _Meta(
                label: 'Installment Type',
                value: switch (state.installmentType) {
                  InstallmentType.currentMonth => 'Current Month',
                  InstallmentType.pendingDues => 'Pending Dues',
                  InstallmentType.advancePayment => 'Advance',
                },
              ),
              // Container(width: 1, height: 24, color: AppColors.borderLight),
              // SizedBox(width: AppSpacing.sm),
              _Meta(
                label: 'Amount',
                value: AppFormatters.currencyDecimal(amount),
              ),
            ],
          ),
          const Divider(),
          if (orderId != null && orderId.isNotEmpty)
            _TransactionRow('Order ID', orderId),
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
  Widget build(BuildContext context) {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = darkMode
        ? AppColors.textPrimaryDark
        : AppColors.textPrimaryLight;
    final secondaryTextColor = darkMode
        ? AppColors.textSecondaryDark
        : AppColors.textSecondaryLight;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppTypography.bodyXSmall(
              color: secondaryTextColor,
            ).copyWith(fontSize: 10),
          ),
          Text(
            value,
            style: AppTypography.bodyXSmall(
              color: primaryTextColor,
            ).copyWith(fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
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
