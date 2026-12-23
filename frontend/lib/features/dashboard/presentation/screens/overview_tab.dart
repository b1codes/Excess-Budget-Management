import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/widgets/load_error.dart';
import '../../../../core/utils/validation_utils.dart';
import '../../../../core/navigation.dart';
import '../../../../core/breakpoints.dart';
import '../../../../core/theme/refractive_glass.dart';
import '../../../../core/widgets/semantics_extensions.dart';
import '../../bloc/dashboard_bloc.dart';
import '../../bloc/dashboard_event.dart';
import '../../bloc/dashboard_state.dart';
import '../../models/allocation.dart';
import '../widgets/allocation_card.dart';
import '../widgets/metric_card.dart';
import '../widgets/sub_goal_distribution_sheet.dart';
import '../../../budget/models/budget_category.dart';
import '../../../goals/models/goal.dart';

class OverviewTab extends StatefulWidget {
  const OverviewTab({super.key});

  @override
  State<OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<OverviewTab> {
  final TextEditingController _amountController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Load the metrics on open. Pull-to-refresh was the only other trigger,
    // and it isn't available with a mouse or trackpad.
    final bloc = context.read<DashboardBloc>();
    if (bloc.state is DashboardInitial) {
      bloc.add(DashboardInitialDataRequested());
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  void _analyzeFunds() {
    final val = ValidationUtils.parseAmount(_amountController.text);
    if (val != null && val > 0) {
      context.read<DashboardBloc>().add(GenerateSuggestionsRequested(val));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid amount')),
      );
    }
  }

  void _showManualAllocation(List<Goal> goals) {
    if (goals.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No goals found. Create one first!')),
      );
      return;
    }

    Goal? selectedGoal;
    final amountController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Manual Allocation'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<Goal>(
                    isExpanded: true,
                    initialValue: selectedGoal,
                    decoration: const InputDecoration(labelText: 'Select Goal'),
                    items: goals.map((g) {
                      return DropdownMenuItem(value: g, child: Text(g.name));
                    }).toList(),
                    onChanged: (val) =>
                        setDialogState(() => selectedGoal = val),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: amountController,
                    decoration: const InputDecoration(
                      labelText: 'Amount',
                      prefixText: r'$',
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => context.popOnce(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (selectedGoal != null) {
                      final amount = ValidationUtils.parseAmount(
                        amountController.text,
                      );
                      if (amount != null && amount > 0) {
                        final allocation = Allocation(
                          id: selectedGoal!.id,
                          name: selectedGoal!.name,
                          amount: amount,
                          type: 'goal',
                          reason: 'Manual allocation',
                        );

                        if (selectedGoal!.subGoals.isNotEmpty) {
                          if (!context.popOnce()) return;
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            builder: (context) => SubGoalDistributionSheet(
                              goal: selectedGoal!,
                              amount: amount,
                              onConfirm: (distribution) {
                                if (!context.popOnce()) return;
                                context.read<DashboardBloc>().add(
                                  AcceptSuggestionRequested(
                                    allocation,
                                    subGoalDistribution: distribution,
                                  ),
                                );
                              },
                            ),
                          );
                        } else {
                          if (!context.popOnce()) return;
                          context.read<DashboardBloc>().add(
                            AcceptSuggestionRequested(allocation),
                          );
                        }
                      }
                    }
                  },
                  child: const Text('Allocate'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, state) {
        final List<Goal> goals = switch (state) {
          DashboardSuggestionsLoaded s => s.goals,
          DashboardDataLoaded d => d.goals,
          _ => [],
        };

        return Scaffold(
          appBar: context.isCompact
              ? AppBar(title: const Text('Overview'))
              : null,
          floatingActionButton: FloatingActionButton.extended(
            // The tab shell keeps every visited tab mounted, so each tab's FAB
            // needs its own hero tag or route transitions find duplicates.
            heroTag: 'overview_fab',
            onPressed: () async {
              await context.pushOnce('/bulk-entry');
              // The overview stays mounted underneath, so pick up whatever
              // was just entered.
              if (context.mounted) {
                context.read<DashboardBloc>().add(DashboardRefreshRequested());
              }
            },
            icon: const Icon(Icons.library_add),
            label: const Text('Bulk Entry'),
          ),
          body: RefreshIndicator(
            onRefresh: () async {
              // Trigger a refresh of current amount if needed,
              // for now we just reset or re-analyze if we have an amount
              final val = ValidationUtils.parseAmount(_amountController.text);
              if (val != null && val > 0) {
                context.read<DashboardBloc>().add(
                  GenerateSuggestionsRequested(val),
                );
              } else {
                context.read<DashboardBloc>().add(
                  DashboardInitialDataRequested(),
                );
              }
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(24.0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildHeader(context),
                      const SizedBox(height: 32),
                      _buildAnalysisInput(context, goals),
                      const SizedBox(height: 32),
                      if (state is DashboardLoading)
                        const Center(
                          child: CircularProgressIndicator(
                            semanticsLabel: 'Loading',
                          ),
                        )
                      else if (state is DashboardDataLoaded) ...[
                        _buildMetrics(context, state),
                        const SizedBox(height: 32),
                      ] else if (state is DashboardSuggestionsLoaded)
                        _buildSuggestionsList(context, state)
                      else if (state is DashboardError)
                        LoadError(
                          message: state.message,
                          onRetry: () => context.read<DashboardBloc>().add(
                            DashboardInitialDataRequested(),
                          ),
                        )
                      else
                        _buildEmptyState(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Financial Overview',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ).asHeading(),
              const SizedBox(height: 8),
              Text(
                'Analyze your funds and optimize your savings.',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          onPressed: () => context.pushOnce('/history'),
          icon: const Icon(Icons.history),
          tooltip: 'Allocation History',
        ),
      ],
    );
  }

  Widget _buildAnalysisInput(BuildContext context, List<Goal> goals) {
    final colorScheme = Theme.of(context).colorScheme;

    return RefractiveGlass(
      borderRadius: 20,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, color: colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'AI Analysis',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'How much do you want to allocate?',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ).asHeading(),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: MergeSemantics(
                    child: Semantics(
                      label: 'Amount to allocate',
                      child: TextField(
                        controller: _amountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                        decoration: InputDecoration(
                          prefixIcon: Icon(
                            Icons.attach_money,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          hintText: '0.00',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 16,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                ElevatedButton(
                  onPressed: _analyzeFunds,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    minimumSize: const Size(64, 64),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 0,
                  ),
                  child: const Icon(
                    Icons.analytics_outlined,
                    semanticLabel: 'Analyze',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: () => _showManualAllocation(goals),
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: const Text('Perform Manual Allocation'),
              style: TextButton.styleFrom(foregroundColor: colorScheme.primary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionsList(
    BuildContext context,
    DashboardSuggestionsLoaded state,
  ) {
    final suggestions = state.result.allocations;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Proposed Allocations',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ).asHeading(),
            ),
            Text(
              '${suggestions.length} items',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        if (state.result.reasoning.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            state.result.reasoning,
            key: const Key('suggestion-reasoning'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            if (context.isCompact || context.hasLargeText) {
              return Column(
                children: suggestions.asMap().entries.map((entry) {
                  final index = entry.key;
                  final s = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: AllocationCard(
                      allocation: s,
                      goals: state.goals,
                      index: index,
                    ),
                  );
                }).toList(),
              );
            }

            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 450,
                // Not an aspect ratio, which made narrow cells too short.
                mainAxisExtent: 230 * context.textScale,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
              ),
              itemCount: suggestions.length,
              itemBuilder: (context, index) {
                return AllocationCard(
                  allocation: suggestions[index],
                  goals: state.goals,
                  index: index,
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(height: 40),
          Icon(
            Icons.savings_outlined,
            size: 80,
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.3),
          ),
          const SizedBox(height: 24),
          Text(
            'Ready to Grow?',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Enter an amount above to see smart\nallocation suggestions for your goals.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetrics(BuildContext context, DashboardDataLoaded state) {
    final netWorth = state.accounts.fold(0.0, (sum, a) => sum + a.balance);

    // Income categories track money coming in, so they aren't budget.
    final budgets = state.budgetCategories.where(
      (b) => b.type == BudgetCategoryType.expense,
    );
    final totalSpent = budgets.fold(0.0, (sum, b) => sum + b.spentAmount);
    final totalLimit = budgets.fold(0.0, (sum, b) => sum + b.limitAmount);
    final budgetProgress = totalLimit > 0
        ? (totalSpent / totalLimit).clamp(0.0, 1.0)
        : 0.0;

    final totalSaved = state.goals.fold(0.0, (sum, g) => sum + g.currentAmount);
    final totalTarget = state.goals.fold(0.0, (sum, g) => sum + g.targetAmount);
    final goalProgress = totalTarget > 0
        ? (totalSaved / totalTarget).clamp(0.0, 1.0)
        : 0.0;

    final currencyFormat = NumberFormat.simpleCurrency(decimalDigits: 0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 800
            ? 3
            : (constraints.maxWidth > 600 ? 2 : 1);

        // A fixed row height rather than an aspect ratio: narrow cells got
        // too short for the Goal Progress card's extra lines.
        return GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            mainAxisExtent: 170 * context.textScale,
          ),
          children: [
            MetricCard(
              title: 'Net Worth',
              value: currencyFormat.format(netWorth),
              icon: Icons.account_balance_wallet_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
            MetricCard(
              title: 'Monthly Budget',
              value:
                  '${currencyFormat.format(totalSpent)} / ${currencyFormat.format(totalLimit)}',
              icon: Icons.pie_chart_outline,
              color: Theme.of(context).colorScheme.primary,
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: budgetProgress,
                      semanticsLabel: 'Budget spent',
                      minHeight: 6,
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: 0.1),
                      valueColor: AlwaysStoppedAnimation(
                        Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            MetricCard(
              title: 'Goal Progress',
              value: '${(goalProgress * 100).toStringAsFixed(0)}%',
              icon: Icons.flag_outlined,
              color: Theme.of(context).colorScheme.tertiary,
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: goalProgress,
                      semanticsLabel: 'Progress across all goals',
                      minHeight: 6,
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.tertiary.withValues(alpha: 0.1),
                      valueColor: AlwaysStoppedAnimation(
                        Theme.of(context).colorScheme.tertiary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${currencyFormat.format(totalSaved)} of ${currencyFormat.format(totalTarget)}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
