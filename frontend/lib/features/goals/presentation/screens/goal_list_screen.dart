import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/navigation.dart';
import '../../../../core/api/api_client.dart';
import '../../../../core/breakpoints.dart';
import '../../../../core/theme/refractive_glass.dart';
import '../../../../core/theme/thermal_glow.dart';
import '../../../../core/widgets/master_detail_layout.dart';
import '../../../../core/widgets/reload_when_shown.dart';
import '../../models/goal.dart';
import '../../repositories/goal_repository.dart';
import '../widgets/goal_card.dart';
import '../widgets/goal_detail_view.dart';
import '../widgets/goal_form_sheet.dart';
import 'goal_detail_screen.dart';

class GoalListScreen extends StatefulWidget {
  const GoalListScreen({super.key});

  @override
  State<GoalListScreen> createState() => _GoalListScreenState();
}

class _GoalListScreenState extends State<GoalListScreen> with ReloadWhenShown {
  late final GoalRepository _goalRepository;
  List<Goal> _goals = [];
  bool _isLoading = true;
  Goal? _selectedGoal;

  @override
  void initState() {
    super.initState();
    _goalRepository = GoalRepository(client: context.read<ApiClient>());
    _loadGoals();
  }

  // Regression: the list loaded once and the tab stays mounted, so progress
  // changed elsewhere (a synced account's balance, an allocation from the
  // overview) didn't show until a restart. Found by the E2E suite.
  @override
  void onShownAgain() => _loadGoals(silent: true);

  Future<void> _loadGoals({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);
    try {
      final goals = await _goalRepository.getGoals();
      if (!mounted) return;
      setState(() {
        _goals = goals;
        _isLoading = false;

        // Sync selected goal if it exists
        if (_selectedGoal != null) {
          _selectedGoal = goals.firstWhere(
            (g) => g.id == _selectedGoal!.id,
            orElse: () => _selectedGoal!,
          );
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  void _showAddGoal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => GoalFormSheet(
        onSave: (name, amount, type, category, targetDate, accountIds) async {
          // The sheet closes without waiting for this, so failures must be
          // reported here or they'd be lost.
          try {
            await _goalRepository.addGoal(
              name,
              amount,
              type,
              category: category,
              targetDate: targetDate,
              accountIds: accountIds,
            );
          } catch (e) {
            if (!mounted) return;
            ScaffoldMessenger.of(
              this.context,
            ).showSnackBar(SnackBar(content: Text('Could not add goal: $e')));
          }
          _loadGoals();
        },
      ),
    );
  }

  /// Deleting a goal also deletes its subgoals and allocations, so ask
  /// first, the same way the goal detail view does.
  Future<void> _confirmDelete(Goal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Goal'),
        content: Text('Are you sure you want to delete "${goal.name}"?'),
        actions: [
          TextButton(
            onPressed: () => context.popOnce(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => context.popOnce(true),
            child: Text(
              'Delete',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _goalRepository.deleteGoal(goal.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not delete goal: $e')));
    }
    _loadGoals();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: context.isCompact
          ? AppBar(
              title: const Text('Financial Goals'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.trending_up),
                  onPressed: () => context.pushOnce('/goals/overtime'),
                  tooltip: 'Overtime Accelerator',
                ),
              ],
            )
          : null,
      body: MasterDetailLayout(
        master: _buildMasterPane(),
        detail: _selectedGoal != null
            ? GoalDetailView(
                key: ValueKey(_selectedGoal!.id),
                goal: _selectedGoal!,
                onUpdate: () => _loadGoals(silent: true),
                onDelete: () {
                  setState(() {
                    _selectedGoal = null;
                  });
                  _loadGoals();
                },
              )
            : null,
      ),
      floatingActionButton: FloatingActionButton(
        // The tab shell keeps every visited tab mounted, so each tab's FAB
        // needs its own hero tag or route transitions find duplicates.
        heroTag: 'goals_fab',
        onPressed: _showAddGoal,
        tooltip: 'Add Goal',
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildMasterPane() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: 'Loading'),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 1 + (_goals.isEmpty ? 1 : _goals.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: ThermalGlow(
              onTap: () => context.pushOnce('/goals/overtime'),
              child: RefractiveGlass(
                child: ListTile(
                  leading: Icon(
                    Icons.trending_up,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text(
                    'Overtime Accelerator',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: const Text(
                    'Simulate how extra hours accelerate your goal completion',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
            ),
          );
        }

        if (_goals.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text(
                'No goals yet. Add one to start saving!',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }

        final goal = _goals[index - 1];
        final isSelected = _selectedGoal?.id == goal.id;
        return GoalCard(
          goal: goal,
          isSelected: isSelected,
          onTap: () async {
            if (context.isCompact) {
              // Already opening, from the first tap of a double tap.
              if (!context.isTopRoute) return;
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => GoalDetailScreen(goal: goal),
                ),
              );
              _loadGoals();
            } else {
              setState(() {
                _selectedGoal = goal;
              });
            }
          },
          onDelete: () => _confirmDelete(goal),
        );
      },
    );
  }
}
