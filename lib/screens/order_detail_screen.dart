import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/pricing.dart';
import '../models/print_order.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/fx.dart';
import '../widgets/status_chip.dart';
import '../widgets/ticket_card.dart';
import 'document_viewer_screen.dart';
import 'otp_verification_screen.dart';

class OrderDetailScreen extends StatefulWidget {
  final String orderId;

  const OrderDetailScreen({super.key, required this.orderId});

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  bool _busy = false;

  Future<void> _payNow(PrintOrder order) async {
    if (_busy) return;
    setState(() => _busy = true);
    final state = context.read<AppState>();
    try {
      // Pays and then sends the document this order has been holding on the
      // device since it was placed — see AppState.payForOrder.
      final paid = await state.payForOrder(order);
      final uploadProblem = paid.uploadProblem;
      if (!mounted) return;
      await showSuccessOverlay(
        context,
        title: 'Payment Successful',
        subtitle: '${rupees(paid.amountPaid.round())} paid for ${order.fileName}.',
        icon: Icons.account_balance_wallet_rounded,
      );
      if (uploadProblem != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(uploadProblem)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is ApiException ? e.message : 'Payment failed')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(PrintOrder order) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await context.read<AppState>().cancelOrder(order);
    } catch (e) {
      // Typically: printing started after this screen last refreshed.
      if (mounted) {
        final message = e is ApiException ? e.message : 'Could not reach the server. Check your connection.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestAndConfirmCollection(PrintOrder order) async {
    if (_busy) return;
    final state = context.read<AppState>();

    setState(() => _busy = true);
    final String email;
    try {
      email = await state.requestCollection(order);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    // The OTP screen owns verification and its own success animation; the
    // stack refresh happens inside confirmCollection. The success popup
    // names the stack the backend says the prints are sitting in.
    String? collectedFrom;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => OtpVerificationScreen(
          title: 'Confirm collection',
          subtitle: 'Enter the 4-digit code sent to '
              '${email.isEmpty ? 'your email' : email}.',
          verifyLabel: 'Confirm collection',
          successTitle: 'Collection Confirmed',
          successSubtitle: 'Enjoy your prints!',
          successSubtitleBuilder: () => (collectedFrom ?? '').isEmpty
              ? null
              : 'Collect your prints from ${stackLabel(collectedFrom!)}.',
          successIcon: Icons.inventory_2_rounded,
          headerIcon: Icons.local_shipping_outlined,
          onVerify: (code) async {
            try {
              collectedFrom = await state.confirmCollection(order, code);
              return null;
            } on ApiException catch (e) {
              return e.message;
            }
          },
          onResend: () async {
            try {
              await state.requestCollection(order);
              return null;
            } on ApiException catch (e) {
              return e.message;
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final order = state.orders.firstWhere((o) => o.id == widget.orderId);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Row(
                children: [
                  Pressable(
                    pressedScale: 0.92,
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.border),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.black.withValues(alpha: 0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.arrow_back_rounded, size: 22),
                    ),
                  ),
                  const Expanded(
                    child: Center(
                      child: Text(
                        'Order Details',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 44),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                children: [
                  FadeSlideIn(child: _summaryTicket(order)),
                  if (order.fileId.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    FadeSlideIn(
                      delay: const Duration(milliseconds: 35),
                      child: _viewDocumentButton(order),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 70),
                    child: _timelineCard(order),
                  ),
                  const SizedBox(height: 16),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 140),
                    child: _costCard(order),
                  ),
                  const SizedBox(height: 20),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 210),
                    child: _actions(context, order),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the order's own document, read back from the print server, which
  /// keeps it readable to its owner until 24 hours after collection.
  ///
  /// The button is always present so the preview is a visible part of an
  /// order rather than something that quietly disappears; it is disabled, with
  /// the reason underneath, once the document is gone.
  Widget _viewDocumentButton(PrintOrder order) {
    final available = order.documentAvailable ||
        // A copy still held on this device is readable even if the server has
        // not confirmed it yet.
        context.read<AppState>().heldDocumentBytes(order.fileId) != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: available
                ? () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => DocumentViewerScreen(order: order)),
                    )
                : null,
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: const Text('View document'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        if (!available)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              order.fileId.isEmpty
                  ? 'There is no document on this order.'
                  : 'This document has been deleted — documents are kept until 24 hours after collection.',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _summaryTicket(PrintOrder order) {
    return TicketCard(
      notchColor: AppColors.bg,
      top: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: AppColors.chip,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.description_outlined, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  order.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${order.id} • ${order.fileSizeKb} KB',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          StatusChip(status: order.status),
        ],
      ),
      bottom: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _settingChip(order.side.label),
          _settingChip('${order.pages} pages'),
          _settingChip(
              '${order.copies} ${order.copies > 1 ? 'copies' : 'copy'}'),
          _settingChip(
            order.scheduledNow
                ? 'Printed now'
                : DateFormat('MMM d, h:mm a').format(order.scheduledAt),
          ),
        ],
      ),
    );
  }

  Widget _settingChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.chip,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }

  static const _timelineSteps = [
    OrderStatus.pending,
    OrderStatus.queued,
    OrderStatus.printing,
    OrderStatus.ready,
    OrderStatus.collected,
  ];

  Widget _timelineCard(PrintOrder order) {
    if (order.status == OrderStatus.cancelled || order.status == OrderStatus.failed) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          children: [
            const Icon(Icons.cancel_outlined, color: AppColors.textSecondary),
            const SizedBox(width: 12),
            Text(
              order.status == OrderStatus.cancelled
                  ? 'This order was cancelled.'
                  : 'This order failed to print.',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }
    final steps = _timelineSteps;
    // awaitingStack (printed, no free stack yet) sits at the same node as
    // ready (printed and sitting in a stack) — both mean "printing is done".
    // scheduled (paid, holding until its print time) sits at the same node
    // as pending — both are "before the print queue".
    final displayStatus = switch (order.status) {
      OrderStatus.awaitingStack => OrderStatus.ready,
      OrderStatus.scheduled => OrderStatus.pending,
      _ => order.status,
    };
    final currentIndex = steps.indexOf(displayStatus);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Status',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < steps.length; i++)
            _timelineStep(
              // While awaiting a free stack, show that nuance on the node
              // that would otherwise just say "Ready to Collect".
              i == currentIndex && order.status == OrderStatus.awaitingStack
                  ? order.status.label
                  : steps[i].label,
              reached: i <= currentIndex,
              isCurrent: i == currentIndex,
              isLast: i == steps.length - 1,
            ),
        ],
      ),
    );
  }

  Widget _timelineStep(
    String label, {
    required bool reached,
    required bool isCurrent,
    required bool isLast,
  }) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOutQuart,
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: reached ? AppColors.black : Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: reached ? AppColors.black : AppColors.border,
                    width: 2,
                  ),
                  boxShadow: isCurrent
                      ? [
                          BoxShadow(
                            color: AppColors.black.withValues(alpha: 0.25),
                            blurRadius: 8,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: reached
                    ? const Icon(Icons.check, size: 13, color: AppColors.white)
                    : null,
              ),
              if (!isLast)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutQuart,
                    width: 2,
                    color: reached ? AppColors.black : AppColors.border,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          Padding(
            padding: EdgeInsets.only(top: 1, bottom: isLast ? 0 : 26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                    color: reached ? AppColors.black : AppColors.textSecondary,
                  ),
                ),
                if (isCurrent)
                  const Text(
                    'Current status',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _costCard(PrintOrder order) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Cost Breakdown',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.chip,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color:
                            order.paid ? AppColors.success : AppColors.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      order.paid ? 'Paid' : 'Payment due',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _costRow('Paper', '${order.pageType} • ${order.colorModeLabel}'),
          _costRow('Side', order.side.label),
          _costRow('Pages per copy', '${order.pages}'),
          _costRow('Copies', '${order.copies}'),
          if (order.costPerPage > 0) ...[
            _costRow('Rate charged', rateLabel(order.costPerPage, order.side)),
            _costRow('Print cost', rupees(order.basePrintCost.round())),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: AppColors.border),
          ),
          Row(
            children: [
              const Text(
                'Total',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              Text(
                rupees(order.cost),
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _costRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppColors.textSecondary,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, PrintOrder order) {
    switch (order.status) {
      case OrderStatus.pending:
        return FilledButton.icon(
          icon: const Icon(Icons.payment_rounded, size: 20),
          label: Text(_busy ? 'Processing…' : 'Pay ${rupees(order.cost)}'),
          onPressed: _busy ? null : () => _payNow(order),
        );
      case OrderStatus.scheduled:
        return Column(
          children: [
            if (order.scheduledFor != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Scheduled for ${DateFormat('MMM d, h:mm a').format(order.scheduledFor!)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.cancel_outlined, size: 20),
              label: Text(_busy ? 'Cancelling…' : 'Cancel Order'),
              onPressed: _busy ? null : () => _cancel(order),
            ),
          ],
        );
      case OrderStatus.ready:
        return Column(
          children: [
            if (order.stackName != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Collect from ${stackLabel(order.stackName!)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
              label: Text(_busy ? 'Processing…' : 'Request Collection'),
              onPressed: _busy ? null : () => _requestAndConfirmCollection(order),
            ),
          ],
        );
      case OrderStatus.awaitingStack:
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text(
            'Your document is printed and waiting for a free pickup slot. '
            "We'll notify you the moment it's ready to collect.",
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
        );
      case OrderStatus.queued:
        return OutlinedButton.icon(
          icon: const Icon(Icons.cancel_outlined, size: 20),
          label: Text(_busy ? 'Cancelling…' : 'Cancel Order'),
          onPressed: _busy ? null : () => _cancel(order),
        );
      case OrderStatus.printing:
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text(
            'Your document is printing now.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
        );
      case OrderStatus.collected:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.check_circle_rounded,
                  color: AppColors.success, size: 22),
              const SizedBox(width: 10),
              // Flexible so a long stack name wraps instead of running off
              // the card.
              Flexible(
                child: Text(
                  order.collectedStackName != null
                      ? 'Collected from ${stackLabel(order.collectedStackName!)} — thank you!'
                      : 'Collected — thank you!',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        );
      case OrderStatus.cancelled:
      case OrderStatus.failed:
        return const SizedBox.shrink();
    }
  }
}
