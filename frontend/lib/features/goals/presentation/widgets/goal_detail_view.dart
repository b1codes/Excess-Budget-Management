import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/utils/validation_utils.dart';
import '../../../../core/navigation.dart';
import '../../../../../core/api/api_client.dart';
import '../../../../core/theme/llc_theme.dart';
import '../../../../core/theme/refractive_glass.dart';
import '../../../../core/widgets/semantics_extensions.dart';
import '../../models/goal.dart';
import '../../models/sub_goal.dart';
import '../../repositories/goal_repository.dart';
import '../../../accounts/bloc/account_bloc.dart';
import '../../../dashboard/presentation/widgets/sub_goal_distribution_sheet.dart';

class GoalDetailView extends StatefulWidget {
  final Goal goal;
  final VoidCallback? onUpdate;
  final VoidCallback? onDelete;

  const GoalDetailView({
    super.key,
    required this.goal,
    this.onUpdate,
    this.onDelete,
  });

  @override
  State<GoalDetailView> createState() => _GoalDetailViewState();
}

class _GoalDetailViewState extends State<GoalDetailView> {
  late final GoalRepository _goalRepository;
  late Goal _currentGoal;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _goalRepository = GoalRepository(client: context.read<ApiClient>());
    _currentGoal = widget.goal;
    _refreshGoal();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  void didUpdateWidget(GoalDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.goal.id != oldWidget.goal.id) {
      _currentGoal = widget.goal;
      _refreshGoal();
    } else if (widget.goal != oldWidget.goal) {
      // The same goal, reloaded by the list with new figures. (build runs
      // after this, so no setState.)
      _currentGoal = widget.goal;
    }
  }

  Future<void> _refreshGoal() async {
    final oldGoal = _currentGoal;
    setState(() => _isLoading = true);
    try {
      final goals = await _goalRepository.getGoals();
      final updatedGoal = goals.firstWhere((g) => g.id == oldGoal.id);

      // The view may be gone (or showing another goal) by the time the
      // request completes.
      if (!mounted || _currentGoal.id != oldGoal.id) return;
      setState(() {
        _currentGoal = updatedGoal;
        _isLoading = false;
      });
      widget.onUpdate?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error refreshing: $e')));
    }
  }

  /// Sends a change to this goal, then shows the result. Returns whether it
  /// worked.
  ///
  /// Regression: the dialogs awaited their request themselves, without a catch.
  /// Offline, the button did nothing and the error was lost, and a second tap
  /// while waiting sent the change twice. Now each dialog closes first.
  Future<bool> _change(Future<void> Function() request, String failure) async {
    if (mounted) setState(() => _isLoading = true);
    try {
      await request();
      if (mounted) setState(() => _isLoading = false);
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$failure: $e')));
      return false;
    }
  }

  void _showAddSubGoal() {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final amountController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Subgoal'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Subgoal Name (e.g., Apple Pencil)',
                ),
                validator: (value) =>
                    ValidationUtils.validateRequired(value, 'Name'),
              ),
              TextFormField(
                controller: amountController,
                decoration: const InputDecoration(labelText: 'Target Amount'),
                keyboardType: TextInputType.number,
                validator: ValidationUtils.validateAmount,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => context.popOnce(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final name = nameController.text.trim();
              final amount = double.parse(amountController.text.trim());
              if (!context.popOnce()) return;
              final added = await _change(
                () => _goalRepository.addSubGoal(_currentGoal.id, name, amount),
                'Could not add subgoal',
              );
              if (added && mounted) _refreshGoal();
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _showEditSubGoalAmount(SubGoal subGoal) {
    final formKey = GlobalKey<FormState>();
    final amountController = TextEditingController(
      text: subGoal.currentAmount.toStringAsFixed(2),
    );

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update ${subGoal.name}'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Current Progress: \$${subGoal.currentAmount.toStringAsFixed(2)} / \$${subGoal.targetAmount.toStringAsFixed(2)}',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: amountController,
                decoration: const InputDecoration(
                  labelText: 'New Current Amount',
                  prefixText: '\$',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                autofocus: true,
                // Not validateAmount: going back to zero is fine here.
                validator: (value) =>
                    ValidationUtils.parseAmount(value ?? '') == null
                    ? 'Enter an amount like 25.00'
                    : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => context.popOnce(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final newAmount = double.parse(amountController.text.trim());
              if (!context.popOnce()) return;
              final updated = await _change(
                () =>
                    _goalRepository.updateSubGoalAmount(subGoal.id, newAmount),
                'Could not update subgoal',
              );
              if (updated && mounted) _refreshGoal();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showManualFundGoal() {
    final formKey = GlobalKey<FormState>();
    final amountController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Fund ${_currentGoal.name}'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: amountController,
            decoration: const InputDecoration(
              labelText: 'Amount to Add',
              prefixText: '\$',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            autofocus: true,
            validator: ValidationUtils.validateAmount,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => context.popOnce(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final amount = double.parse(amountController.text.trim());
              if (!context.popOnce()) return;
              if (_currentGoal.subGoals.isNotEmpty) {
                _showSubGoalDistribution(amount);
              } else {
                _applyManualFunding(amount, {});
              }
            },
            child: const Text('Next'),
          ),
        ],
      ),
    );
  }

  void _showSubGoalDistribution(double amount) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => SubGoalDistributionSheet(
        goal: _currentGoal,
        amount: amount,
        onConfirm: (distribution) {
          if (!context.popOnce()) return;
          _applyManualFunding(amount, distribution);
        },
      ),
    );
  }

  Future<void> _applyManualFunding(
    double totalAmount,
    Map<String, double> distribution,
  ) async {
    // The goal can be closed under its dialog. Save what was confirmed anyway.
    if (mounted) setState(() => _isLoading = true);
    var saved = 0.0;
    try {
      // The backend rolls each allocation into the goal (and the subgoal,
      // when sub_goal_id is set), so allocations are the only write needed.
      // Patching subgoal amounts as well would count the money twice.
      if (distribution.isNotEmpty) {
        for (final entry in distribution.entries) {
          if (entry.value <= 0) continue;
          await _goalRepository.insertAllocation(
            _currentGoal.id,
            entry.value,
            subGoalId: entry.key,
          );
          saved += entry.value;
        }
      } else {
        await _goalRepository.insertAllocation(_currentGoal.id, totalAmount);
      }

      if (!mounted) return;
      await _refreshGoal();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Goal successfully funded!')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      // Some subgoals may have their share already. Say so and show it, or the
      // user funds them again with the rest.
      final partly = saved > 0
          ? 'Only \$${saved.toStringAsFixed(2)} of '
                '\$${totalAmount.toStringAsFixed(2)} was added. '
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${partly}Error funding goal: $e')),
      );
      if (saved > 0) await _refreshGoal();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _currentGoal.targetAmount > 0
        ? _currentGoal.currentAmount / _currentGoal.targetAmount
        : 0.0;

    return RefreshIndicator(
      onRefresh: _refreshGoal,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 24.0,
                vertical: 8.0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      _currentGoal.name,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ).asHeading(),
                  ),
                  Row(
                    children: [
                      if (_isLoading)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: 'Refreshing',
                          ),
                        )
                      else
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          onPressed: _refreshGoal,
                          tooltip: 'Refresh',
                        ),
                      IconButton(
                        icon: Icon(
                          Icons.delete_outline,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        tooltip: 'Delete Goal',
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text('Delete Goal'),
                              content: Text(
                                'Are you sure you want to delete "${_currentGoal.name}"?',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => context.popOnce(),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    if (!context.popOnce()) return;
                                    final deleted = await _change(
                                      () => _goalRepository.deleteGoal(
                                        _currentGoal.id,
                                      ),
                                      'Could not delete goal',
                                    );
                                    if (deleted && mounted) {
                                      widget.onDelete?.call();
                                    }
                                  },
                                  child: Text(
                                    'Delete',
                                    style: TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildParentProgressCard(progress),
                  const SizedBox(height: 32),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          'Line Items (Subgoals)',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ).asHeading(),
                      ),
                      if (_currentGoal.accountIds.isEmpty)
                        IconButton(
                          onPressed: _showAddSubGoal,
                          tooltip: 'Add Subgoal',
                          icon: const Icon(Icons.add_circle_outline),
                          color: Theme.of(context).colorScheme.primary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_currentGoal.accountIds.isNotEmpty)
                    BlocBuilder<AccountBloc, AccountState>(
                      builder: (context, state) {
                        if (state is AccountLoaded) {
                          final linkedAccounts = state.accounts
                              .where(
                                (a) => _currentGoal.accountIds.contains(a.id),
                              )
                              .toList();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 8,
                                  bottom: 8,
                                ),
                                child: const Text(
                                  'Linked Accounts:',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ).asHeading(),
                              ),
                              ...linkedAccounts.map(
                                (a) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.account_balance_wallet,
                                        size: 16,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(a.name)),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            '\$${a.balance.toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),
                  if (_currentGoal.subGoals.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32.0),
                        child: Text(
                          'No subgoals yet. Breakdown your goal into line items!',
                        ),
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _currentGoal.subGoals.length,
                      itemBuilder: (context, index) {
                        return _buildSubGoalItem(_currentGoal.subGoals[index]);
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParentProgressCard(double progress) {
    final isCompleted = _currentGoal.isCompleted;
    final colorScheme = Theme.of(context).colorScheme;
    final progressColor = isCompleted
        ? colorScheme.tertiary
        : colorScheme.primary;

    return RefractiveGlass(
      borderRadius: 20,
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'Overall Progress',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isCompleted)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.tertiary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colorScheme.tertiary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle,
                              color: colorScheme.tertiary,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Completed',
                              style: TextStyle(
                                color: colorScheme.tertiary,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_currentGoal.accountIds.isNotEmpty) ...[
                      if (isCompleted) const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.sync,
                              color: colorScheme.primary,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Synced',
                              style: TextStyle(
                                color: colorScheme.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Side by side, or below each other rather than breaking a number.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '\$${_currentGoal.currentAmount.toStringAsFixed(2)}',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                  Text(
                    'Target: \$${_currentGoal.targetAmount.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: progressColor,
                minHeight: 8,
                semanticsLabel: 'Overall progress',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${(progress * 100).toStringAsFixed(0)}% Complete',
              style: TextStyle(
                color: progressColor,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (_currentGoal.accountIds.isEmpty) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _showManualFundGoal,
                  icon: const Icon(Icons.add_card),
                  label: const Text('Fund Goal'),
                  style: FilledButton.styleFrom(
                    backgroundColor: isCompleted
                        ? LLCColors.affirmMint
                        : colorScheme.primary,
                    foregroundColor: isCompleted
                        ? LLCColors.voidBlack
                        : colorScheme.onPrimary,
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.info_outline,
                      color: colorScheme.primary,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Synced with Account Balances',
                        style: TextStyle(
                          color: colorScheme.primary,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSubGoalItem(SubGoal subGoal) {
    final subProgress = subGoal.targetAmount > 0
        ? subGoal.currentAmount / subGoal.targetAmount
        : 0.0;
    final isCompleted = subGoal.isCompleted;
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RefractiveGlass(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            subGoal.name,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (isCompleted) ...[
                          const SizedBox(width: 8),
                          Icon(
                            Icons.check_circle,
                            color: colorScheme.tertiary,
                            size: 16,
                            semanticLabel: 'Completed',
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_currentGoal.accountIds.isEmpty)
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          onPressed: () => _showEditSubGoalAmount(subGoal),
                          tooltip: 'Edit Amount',
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () async {
                            // Also stops the second tap of a double tap.
                            if (_isLoading) return;
                            final deleted = await _change(
                              () => _goalRepository.deleteSubGoal(subGoal.id),
                              'Could not delete subgoal',
                            );
                            if (deleted && mounted) _refreshGoal();
                          },
                          tooltip: 'Delete Subgoal',
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      '\$${subGoal.currentAmount.toStringAsFixed(2)} of \$${subGoal.targetAmount.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: isCompleted ? colorScheme.tertiary : null,
                        fontWeight: isCompleted ? FontWeight.bold : null,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text('${(subProgress * 100).toStringAsFixed(0)}%'),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: subProgress.clamp(0.0, 1.0),
                  backgroundColor: colorScheme.surfaceContainerHighest,
                  color: isCompleted ? colorScheme.tertiary : null,
                  minHeight: 8,
                  semanticsLabel: '${subGoal.name} progress',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
