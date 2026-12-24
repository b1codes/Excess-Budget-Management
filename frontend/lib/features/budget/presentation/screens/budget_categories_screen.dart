import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/breakpoints.dart';
import '../../../../core/theme/refractive_glass.dart';
import '../../../../core/widgets/semantics_extensions.dart';
import '../../bloc/budget_bloc.dart';
import '../widgets/budget_category_card.dart';
import '../widgets/budget_category_form_sheet.dart';
import '../widgets/budget_category_detail_view.dart';
import '../../models/budget_category.dart';

class BudgetCategoriesScreen extends StatefulWidget {
  const BudgetCategoriesScreen({super.key});

  @override
  State<BudgetCategoriesScreen> createState() => _BudgetCategoriesScreenState();
}

class _BudgetCategoriesScreenState extends State<BudgetCategoriesScreen> {
  @override
  void initState() {
    super.initState();
    context.read<BudgetBloc>().add(LoadBudgets());
  }

  void _showCategoryForm([BudgetCategory? budgetCategory]) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: BudgetCategoryFormSheet(category: budgetCategory),
      ),
    );
  }

  void _showCategoryDetail(BudgetCategory category) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => BudgetCategoryDetailView(category: category),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: context.isCompact
          ? AppBar(
              title: const Text('Budget Categories'),
              backgroundColor: Colors.transparent,
              elevation: 0,
            )
          : null,
      body: BlocBuilder<BudgetBloc, BudgetState>(
        builder: (context, state) {
          if (state is BudgetLoading) {
            return const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Loading'),
            );
          } else if (state is BudgetError) {
            return Center(
              child: Text('Error: ${state.message}').asLiveRegion(),
            );
          } else if (state is BudgetLoaded) {
            // Totals cover spending only: income categories track money
            // coming in against a target, so they aren't budget.
            double totalBudget = 0;
            double totalSpent = 0;
            for (final cat in state.categories) {
              if (cat.type != BudgetCategoryType.expense) continue;
              totalBudget += cat.limitAmount;
              totalSpent += cat.spentAmount;
            }
            final overallPercent = totalBudget > 0
                ? (totalSpent / totalBudget).clamp(0.0, 1.0)
                : 0.0;

            return CustomScrollView(
              slivers: [
                // Summary Header
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: RefractiveGlass(
                      borderRadius: 20,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Total Budget Allocation',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ).asHeading(),
                            const SizedBox(height: 8),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '\$${totalSpent.toStringAsFixed(0)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .displayMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                  Text(
                                    ' / \$${totalBudget.toStringAsFixed(0)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: overallPercent,
                                minHeight: 8,
                                semanticsLabel: 'Budget spent',
                                backgroundColor: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                color: overallPercent > 0.9
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Content
                if (state.categories.isEmpty)
                  SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.account_balance_wallet_outlined,
                            size: 64,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No categories yet',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Tap + to create your first budget category.',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: context.isCompact || context.hasLargeText
                        ? SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final category = state.categories[index];
                              final percent = category.limitAmount > 0
                                  ? (category.spentAmount /
                                            category.limitAmount)
                                        .clamp(0.0, 1.0)
                                  : 0.0;

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: BudgetCategoryCard(
                                  category: category,
                                  percent: percent,
                                  onTap: () => _showCategoryDetail(category),
                                ),
                              );
                            }, childCount: state.categories.length),
                          )
                        : SliverGrid(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: context.isMedium ? 2 : 3,
                                  mainAxisSpacing: 12,
                                  crossAxisSpacing: 12,
                                  mainAxisExtent: 170 * context.textScale,
                                ),
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final category = state.categories[index];
                              final percent = category.limitAmount > 0
                                  ? (category.spentAmount /
                                            category.limitAmount)
                                        .clamp(0.0, 1.0)
                                  : 0.0;

                              return BudgetCategoryCard(
                                category: category,
                                percent: percent,
                                onTap: () => _showCategoryDetail(category),
                              );
                            }, childCount: state.categories.length),
                          ),
                  ),

                // Bottom padding for FAB
                const SliverToBoxAdapter(child: SizedBox(height: 80)),
              ],
            );
          }
          return const Center(child: Text('Failed to load budget categories.'));
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        // The tab shell keeps every visited tab mounted, so each tab's FAB
        // needs its own hero tag or route transitions find duplicates.
        heroTag: 'budget_fab',
        onPressed: () => _showCategoryForm(),
        icon: const Icon(Icons.add),
        label: const Text('Add Category'),
      ),
    );
  }
}
