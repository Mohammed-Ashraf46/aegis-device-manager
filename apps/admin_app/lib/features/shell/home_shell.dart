import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_updater.dart';
import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../widgets/admin_widgets.dart';
import '../../widgets/update_dialog.dart';
import '../activity/activity_screen.dart';
import '../devices/devices_screen.dart';
import '../files/files_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;
  final Set<int> _visited = {0};
  final AppUpdater _updater = AppUpdater();
  bool _checkingUpdates = false;
  String? _versionLabel;

  @override
  void initState() {
    super.initState();
    _initVersionAndCheckUpdates();
  }

  Future<void> _initVersionAndCheckUpdates() async {
    final current = await _updater.getCurrentVersion();
    if (mounted) {
      setState(() => _versionLabel = 'v${current.versionName}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    await _checkForUpdates(manual: false);
  }

  Future<void> _checkForUpdates({bool manual = true}) async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    try {
      final client = ref.read(supabaseClientProvider);
      final current = await _updater.getCurrentVersion();
      final release = await _updater.checkForUpdate(supabase: client);
      if (!mounted) return;
      if (release != null) {
        await showAppUpdateDialog(
          context,
          release: release,
          current: current,
          updater: _updater,
        );
      } else if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Aegis Admin v${current.versionName} is up to date.'),
          ),
        );
      }
    } catch (_) {
      if (manual && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not check for updates.')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  static const List<_NavDestination> _destinations = [
    _NavDestination(
      title: 'Devices',
      eyebrow: 'ENDPOINT FLEET',
      icon: Icons.devices_outlined,
      selectedIcon: Icons.devices,
    ),
    _NavDestination(
      title: 'Shared Files',
      eyebrow: 'FILE VAULT',
      icon: Icons.folder_shared_outlined,
      selectedIcon: Icons.folder_shared,
    ),
    _NavDestination(
      title: 'Activity',
      eyebrow: 'AUDIT STREAM',
      icon: Icons.receipt_long_outlined,
      selectedIcon: Icons.receipt_long,
    ),
  ];

  void _select(int index) {
    if (_index == index) return;
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AdminPalette.neonRed.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AdminPalette.neonRed.withValues(alpha: 0.4),
                ),
              ),
              child: const Icon(
                Icons.logout_rounded,
                size: 18,
                color: AdminPalette.neonRed,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Text('Sign out of console?')),
          ],
        ),
        content: const Text(
          'Your operator session will end on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(authControllerProvider.notifier).signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _destinations[_index];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 840;

        final body = IndexedStack(
          index: _index,
          children: [
            TickerMode(
              enabled: _index == 0,
              child: DevicesScreen(isActive: _index == 0),
            ),
            TickerMode(
              enabled: _index == 1,
              child: _visited.contains(1)
                  ? const FilesScreen()
                  : const SizedBox.shrink(),
            ),
            TickerMode(
              enabled: _index == 2,
              child: _visited.contains(2)
                  ? const ActivityScreen()
                  : const SizedBox.shrink(),
            ),
          ],
        );

        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                _SidebarPanel(
                  destinations: _destinations,
                  currentIndex: _index,
                  onSelect: _select,
                  onCheckUpdates: () => _checkForUpdates(manual: true),
                  checkingUpdates: _checkingUpdates,
                  versionLabel: _versionLabel,
                  onSignOut: _confirmSignOut,
                ),
                Expanded(
                  child: Column(
                    children: [
                      _ConsoleHeader(
                        destination: current,
                        showMenuButton: false,
                        onSignOut: _confirmSignOut,
                      ),
                      Expanded(child: body),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Scaffold(
          appBar: _ConsoleHeader(
            destination: current,
            showMenuButton: true,
            onSignOut: _confirmSignOut,
          ),
          drawer: _ConsoleDrawer(
            destinations: _destinations,
            currentIndex: _index,
            onSelect: _select,
            onCheckUpdates: () => _checkForUpdates(manual: true),
            checkingUpdates: _checkingUpdates,
            versionLabel: _versionLabel,
            onSignOut: _confirmSignOut,
          ),
          body: body,
          bottomNavigationBar: Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AdminPalette.glassBorder)),
            ),
            child: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _select,
              destinations: [
                for (final d in _destinations)
                  NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.title == 'Shared Files' ? 'Files' : d.title,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NavDestination {
  const _NavDestination({
    required this.title,
    required this.eyebrow,
    required this.icon,
    required this.selectedIcon,
  });

  final String title;
  final String eyebrow;
  final IconData icon;
  final IconData selectedIcon;
}

class _ConsoleHeader extends StatelessWidget implements PreferredSizeWidget {
  const _ConsoleHeader({
    required this.destination,
    required this.showMenuButton,
    required this.onSignOut,
  });

  final _NavDestination destination;
  final bool showMenuButton;
  final VoidCallback onSignOut;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64 + MediaQuery.paddingOf(context).top,
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      decoration: BoxDecoration(
        color: AdminPalette.bgSecondary.withValues(alpha: 0.72),
        border: const Border(
          bottom: BorderSide(color: AdminPalette.glassBorder),
        ),
      ),
      child: Row(
        children: [
          if (showMenuButton) ...[
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Navigation menu',
                onPressed: () => Scaffold.of(context).openDrawer(),
                icon: const Icon(Icons.menu, color: AdminPalette.textPrimary),
              ),
            ),
          ] else
            const SizedBox(width: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AdminPalette.neonRed.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: AdminPalette.neonRed.withValues(alpha: 0.38)),
            ),
            child: Text(
              destination.eyebrow,
              style: AdminMono.code(
                context,
                color: AdminPalette.neonRed,
                size: 11,
                weight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              destination.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AdminPalette.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const AdminStatusChip(
            label: 'LIVE',
            tone: AdminTone.online,
            pulse: true,
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Sign out',
            onPressed: onSignOut,
            icon: const Icon(Icons.logout_outlined, color: AdminPalette.textMuted, size: 20),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

class _SidebarPanel extends StatelessWidget {
  const _SidebarPanel({
    required this.destinations,
    required this.currentIndex,
    required this.onSelect,
    required this.onCheckUpdates,
    required this.checkingUpdates,
    required this.versionLabel,
    required this.onSignOut,
  });

  final List<_NavDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onCheckUpdates;
  final bool checkingUpdates;
  final String? versionLabel;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 244,
      decoration: BoxDecoration(
        color: AdminPalette.bgSecondary.withValues(alpha: 0.88),
        border: const Border(
          right: BorderSide(color: AdminPalette.glassBorder),
        ),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 20, 18, 18),
              child: _BrandHeader(),
            ),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              child: Text(
                'CONSOLE MODULES',
                style: AdminMono.code(
                  context,
                  color: AdminPalette.textMuted,
                  size: 10,
                  weight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 4),
            for (var i = 0; i < destinations.length; i++)
              _NavTile(
                destination: destinations[i],
                selected: i == currentIndex,
                onTap: () => onSelect(i),
              ),
            const Spacer(),
            const Divider(height: 1),
            _UpdateTile(
              checking: checkingUpdates,
              versionLabel: versionLabel,
              onTap: onCheckUpdates,
            ),
            _SignOutTile(onTap: onSignOut),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _ConsoleDrawer extends StatelessWidget {
  const _ConsoleDrawer({
    required this.destinations,
    required this.currentIndex,
    required this.onSelect,
    required this.onCheckUpdates,
    required this.checkingUpdates,
    required this.versionLabel,
    required this.onSignOut,
  });

  final List<_NavDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onCheckUpdates;
  final bool checkingUpdates;
  final String? versionLabel;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: AdminPalette.bgSecondary,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: AdminPalette.glassBorder),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.all(20),
              child: _BrandHeader(),
            ),
            const Divider(height: 1),
            const SizedBox(height: 10),
            for (var i = 0; i < destinations.length; i++)
              _NavTile(
                destination: destinations[i],
                selected: i == currentIndex,
                onTap: () {
                  Navigator.pop(context);
                  onSelect(i);
                },
              ),
            const Spacer(),
            const Divider(height: 1),
            _UpdateTile(
              checking: checkingUpdates,
              versionLabel: versionLabel,
              onTap: () {
                Navigator.pop(context);
                onCheckUpdates();
              },
            ),
            _SignOutTile(
              onTap: () {
                Navigator.pop(context);
                onSignOut();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            gradient: LinearGradient(
              colors: [
                AdminPalette.neonRed.withValues(alpha: 0.24),
                AdminPalette.electricRed.withValues(alpha: 0.10),
              ],
            ),
            border: Border.all(color: AdminPalette.neonRed.withValues(alpha: 0.45)),
          ),
          child: const Icon(Icons.shield_outlined, color: AdminPalette.neonRed, size: 20),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AEGIS',
              style: AdminMono.code(
                context,
                color: AdminPalette.textPrimary,
                size: 15,
                weight: FontWeight.w800,
                letterSpacing: 1.4,
              ),
            ),
            Text(
              'ADMIN CONSOLE',
              style: AdminMono.code(
                context,
                color: AdminPalette.neonRed,
                size: 9.5,
                weight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Custom navigation item using [Material] + [InkWell] so ink splashes render
/// cleanly without triggering Flutter's `ListTile` inside `DecoratedBox` assertion.
class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected
              ? AdminPalette.neonRed.withValues(alpha: 0.13)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AdminPalette.neonRed.withValues(alpha: 0.42)
                : Colors.transparent,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            splashColor: AdminPalette.neonRed.withValues(alpha: 0.14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    selected ? destination.selectedIcon : destination.icon,
                    size: 20,
                    color: selected ? AdminPalette.neonRed : AdminPalette.textMuted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      destination.title,
                      style: TextStyle(
                        color: selected ? AdminPalette.textPrimary : AdminPalette.textSecondary,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  if (selected)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: AdminPalette.neonRed,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateTile extends StatelessWidget {
  const _UpdateTile({
    required this.checking,
    required this.versionLabel,
    required this.onTap,
  });

  final bool checking;
  final String? versionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: checking ? null : onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                if (checking)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AdminPalette.cyan,
                    ),
                  )
                else
                  const Icon(
                    Icons.system_update_outlined,
                    color: AdminPalette.cyan,
                    size: 20,
                  ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Check Updates',
                    style: TextStyle(
                      color: AdminPalette.textSecondary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (versionLabel != null)
                  Text(
                    versionLabel!,
                    style: AdminMono.code(
                      context,
                      color: AdminPalette.textMuted,
                      size: 11,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SignOutTile extends StatelessWidget {
  const _SignOutTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.logout_outlined, color: AdminPalette.textMuted, size: 20),
                SizedBox(width: 12),
                Text(
                  'Sign out',
                  style: TextStyle(
                    color: AdminPalette.textSecondary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
