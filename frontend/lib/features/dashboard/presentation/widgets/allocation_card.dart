import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/breakpoints.dart';
import '../../../../core/navigation.dart';
import '../../../../core/theme/refractive_glass.dart';
import '../../../../core/theme/thermal_glow.dart';
import '../../bloc/dashboard_bloc.dart';
import '../../bloc/dashboard_event.dart';
import '../../models/allocation.dart';
import '../widgets/sub_goal_distribution_sheet.dart';
import '../../../goals/models/goal.dart';

class AllocationCard extends StatefulWidget {
  final Allocation allocation;
  final List<Goal> goals;
  final int index;

  const AllocationCard({
    super.key,
    required this.allocation,
    required this.goals,
    required this.index,
  });

  @override
  State<AllocationCard> createState() => _AllocationCardState();
}

class _AllocationCardState extends State<AllocationCard> {
  /// The card stays up after accepting, so that the rest can be accepted too.
  /// Without this, a double tap allocated the money twice.
  bool _accepted = false;

  void _handleAccept(BuildContext context) {
    if (widget.allocation.type == 'goal') {
      final goal = widget.goals.firstWhere((g) => g.id == widget.allocation.id);
      if (goal.subGoals.isNotEmpty) {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          builder: (context) => SubGoalDistributionSheet(
            goal: goal,
            amount: widget.allocation.amount,
            onConfirm: (distribution) {
              if (!context.popOnce()) return;
              // A refresh can have replaced this card in the meantime.
              if (mounted) setState(() => _accepted = true);
              context.read<DashboardBloc>().add(
                AcceptSuggestionRequested(
                  widget.allocation,
                  subGoalDistribution: distribution,
                ),
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Distributed and accepted allocation for ${widget.allocation.name}',
                  ),
                ),
              );
            },
          ),
        );
        return;
      }
    }

    // Default fallback for accounts or flat goals
    if (_accepted) return;
    setState(() => _accepted = true);
    context.read<DashboardBloc>().add(
      AcceptSuggestionRequested(widget.allocation),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Accepted allocation for ${widget.allocation.name}'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isGoal = widget.allocation.type == 'goal';
    final icon = isGoal
        ? Icons.flag_rounded
        : Icons.account_balance_wallet_rounded;
    final color = Theme.of(context).colorScheme.primary;

    Goal? targetGoal;
    if (isGoal) {
      try {
        targetGoal = widget.goals.firstWhere(
          (g) => g.id == widget.allocation.id,
        );
      } catch (_) {
        targetGoal = null;
      }
    }
    final isCompleted = targetGoal?.isCompleted ?? false;

    // Wider screens lay the cards out in a grid of fixed-height cells. On a
    // phone, or with large text, there's room to show everything.
    final inGrid = !context.isCompact && !context.hasLargeText;
    final maxNameLines = inGrid ? 1 : null;
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            widget.allocation.name,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            maxLines: maxNameLines,
            overflow: maxNameLines == null ? null : TextOverflow.ellipsis,
          ),
        ),
        if (isCompleted) ...[
          const SizedBox(width: 8),
          Icon(
            Icons.check_circle,
            color: Theme.of(context).colorScheme.tertiary,
            size: 16,
            semanticLabel: 'Completed',
          ),
        ],
      ],
    );
    final maxReasonLines = inGrid ? 2 : null;

    return TweenAnimationBuilder<double>(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Duration(milliseconds: 400 + (widget.index * 150)),
      curve: Curves.easeOutQuart,
      tween: Tween(begin: 0.0, end: 1.0),
      builder: (context, value, child) {
        return Transform.translate(
          offset: Offset(0, 30 * (1 - value)),
          child: Opacity(opacity: value, child: child),
        );
      },
      child: RefractiveGlass(
        borderRadius: 20,
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: color, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, header) {
                        final amount = ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: header.maxWidth / (inGrid ? 2 : 1),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '\$${widget.allocation.amount.toStringAsFixed(2)}',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: color,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ),
                        );
                        if (inGrid) {
                          return Row(
                            children: [
                              Expanded(child: name),
                              const SizedBox(width: 8),
                              amount,
                            ],
                          );
                        }
                        // The amount goes below a name that needs the room.
                        return SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 8,
                            children: [name, amount],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isGoal ? 'Savings Goal' : 'Account Deposit',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      widget.allocation.reason,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(height: 1.5),
                      maxLines: maxReasonLines,
                      overflow: maxReasonLines == null
                          ? null
                          : TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ThermalGlow(
                        borderRadius: 12,
                        onTap: _accepted ? null : () => _handleAccept(context),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: color.withValues(alpha: 0.5),
                              width: 0.75,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.check_circle_outline,
                                size: 18,
                                color: color,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _accepted ? 'Accepted' : 'Accept Suggestion',
                                  style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
