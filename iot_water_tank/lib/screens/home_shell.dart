import 'package:flutter/material.dart';
import '../config/build_config.dart';
import '../utils/open_link.dart';
import '../widgets/ui.dart';
import 'app_settings_screen.dart';
import 'device_list_screen.dart';

/// Home after sign-in: the pages of the build's menu (home.menu).
///
/// One page and no links: that page alone, as before. Otherwise a bottom
/// bar in menu order; past [_barMax] entries the rest go on a "More" page.
/// Links open in the browser. The first page is home.homeId.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _barMax = 5;

  late final List<MenuItemConfig> _bar;
  late final List<MenuItemConfig> _more;
  late int _index;

  @override
  void initState() {
    super.initState();
    final config = BuildConfig.current;
    final items = config.shownMenu;
    final home = items[config.homeIndex];
    if (items.length <= _barMax) {
      _bar = items;
      _more = const [];
    } else {
      _bar = items.take(_barMax - 1).toList();
      _more = items.skip(_barMax - 1).toList();
      // Keep the first page on the bar
      if (!_bar.contains(home)) {
        _more.insert(_more.indexOf(home), _bar.last);
        _more.remove(home);
        _bar[_bar.length - 1] = home;
      }
    }
    _index = _bar.indexOf(home);
  }

  bool get _hasSettingsPage => BuildConfig.current.shownMenu.any((i) => i.type == 'settings');

  Widget _page(MenuItemConfig item) {
    switch (item.type) {
      case 'settings':
        return const AppSettingsScreen();
      case 'devices':
      default:
        return DeviceListScreen(showSettingsButton: !_hasSettingsPage);
    }
  }

  void _select(int i) {
    if (i == _bar.length) return setState(() => _index = i); // More
    final item = _bar[i];
    if (item.type == 'link') {
      openLink(context, item.url!);
      return;
    }
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final pages = _bar.where((i) => i.type != 'link').toList();
    if (pages.length == 1 && _bar.length == 1) return _page(pages.single);

    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          for (final item in _bar) item.type == 'link' ? const SizedBox.shrink() : _page(item),
          if (_more.isNotEmpty) _MorePage(items: _more, page: _page),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: [
          for (final item in _bar) NavigationDestination(icon: Icon(item.iconData), label: item.label),
          if (_more.isNotEmpty) const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ],
      ),
    );
  }
}

/// Menu entries that did not fit on the bar
class _MorePage extends StatelessWidget {
  final List<MenuItemConfig> items;
  final Widget Function(MenuItemConfig) page;

  const _MorePage({required this.items, required this.page});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Group(children: [
            for (final item in items)
              ListTile(
                leading: Icon(item.iconData),
                title: Text(item.label),
                trailing: Icon(item.type == 'link' ? Icons.open_in_new : Icons.chevron_right, size: 18),
                onTap: () => item.type == 'link'
                    ? openLink(context, item.url!)
                    : Navigator.push(context, MaterialPageRoute(builder: (_) => page(item))),
              ),
          ]),
        ],
      ),
    );
  }
}
