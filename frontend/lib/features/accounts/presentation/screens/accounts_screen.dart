import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/navigation.dart';
import '../../../../core/breakpoints.dart';
import '../../../../core/widgets/master_detail_layout.dart';
import '../../../../core/widgets/semantics_extensions.dart';
import '../../bloc/account_bloc.dart';
import '../../models/account.dart';
import '../widgets/account_card.dart';
import '../widgets/account_detail_view.dart';

class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  Account? _selectedAccount;

  @override
  void initState() {
    super.initState();
    context.read<AccountBloc>().add(LoadAccounts());
  }

  void _showAccountDialog([Account? account]) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(account == null ? 'Add Account' : 'Edit Account'),
          content: SingleChildScrollView(
            child: AccountForm(
              account: account,
              onSaved: () => context.popOnce(),
              onCancel: () => context.popOnce(),
            ),
          ),
        );
      },
    );
  }

  void _showAccountDetail(Account account) {
    if (context.isCompact) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: AccountDetailView(
            account: account,
            onDelete: () => context.popOnce(),
          ),
        ),
      );
    } else {
      setState(() {
        _selectedAccount = account;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: context.isCompact ? AppBar(title: const Text('Accounts')) : null,
      body: BlocListener<AccountBloc, AccountState>(
        listener: (context, state) {
          if (state is AccountLoaded && _selectedAccount != null) {
            setState(() {
              _selectedAccount = state.accounts.firstWhere(
                (a) => a.id == _selectedAccount!.id,
                orElse: () => _selectedAccount!,
              );
            });
          }
        },
        child: MasterDetailLayout(
          master: BlocBuilder<AccountBloc, AccountState>(
            builder: (context, state) {
              if (state is AccountLoading) {
                return const Center(
                  child: CircularProgressIndicator(semanticsLabel: 'Loading'),
                );
              } else if (state is AccountError) {
                return Center(
                  child: Text('Error: ${state.message}').asLiveRegion(),
                );
              } else if (state is AccountLoaded) {
                if (state.accounts.isEmpty) {
                  return const Center(
                    child: Text('No accounts found. Add one!'),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: state.accounts.length,
                  itemBuilder: (context, index) {
                    final account = state.accounts[index];
                    final isSelected = _selectedAccount?.id == account.id;

                    return AccountCard(
                      account: account,
                      isSelected: isSelected,
                      onTap: () => _showAccountDetail(account),
                    );
                  },
                );
              }
              return const Center(child: Text('Failed to load accounts.'));
            },
          ),
          detail: _selectedAccount != null
              ? AccountDetailView(
                  key: ValueKey(_selectedAccount!.id),
                  account: _selectedAccount!,
                  onDelete: () {
                    setState(() {
                      _selectedAccount = null;
                    });
                  },
                )
              : null,
        ),
      ),
      floatingActionButton: FloatingActionButton(
        // The tab shell keeps every visited tab mounted, so each tab's FAB
        // needs its own hero tag or route transitions find duplicates.
        heroTag: 'accounts_fab',
        onPressed: () => _showAccountDialog(),
        tooltip: 'Add Account',
        child: const Icon(Icons.add),
      ),
    );
  }
}
