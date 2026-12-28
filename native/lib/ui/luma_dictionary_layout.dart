import 'package:flutter/material.dart';

/// The desktop keeps the established dialog. Mobile uses the actual dialog
/// constraints above the platform keyboard, without a fixed 400px content
/// box or a zero-height Expanded result list. The lookup service remains in
/// the caller; this widget neither saves nor manufactures dictionary data.
class LumaDictionaryLayout extends StatelessWidget {
  const LumaDictionaryLayout({
    super.key,
    required this.query,
    required this.tabs,
    required this.loading,
    required this.emptyMessage,
    required this.itemCount,
    required this.itemBuilder,
    required this.footer,
    required this.onClose,
  });
  final Widget query, tabs, footer;
  final bool loading;
  final String emptyMessage;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback onClose;

  Widget _results() => itemCount == 0
      ? Center(child: Text(emptyMessage, textAlign: TextAlign.center))
      : ListView.separated(
          key: const ValueKey('dictionary-results'),
          itemCount: itemCount,
          separatorBuilder: (_, _) => const Divider(),
          itemBuilder: itemBuilder,
        );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) {
      final inset = MediaQuery.viewInsetsOf(context).bottom;
      if (viewport.maxWidth > 760 && viewport.maxHeight - inset >= 600) {
        return AlertDialog(
          title: const Text('Dictionary'),
          content: SizedBox(
            width: 480,
            height: 400,
            child: Column(
              children: [
                query,
                tabs,
                if (loading) const LinearProgressIndicator(),
                Expanded(child: _results()),
                footer,
              ],
            ),
          ),
          actions: [TextButton(onPressed: onClose, child: const Text('Close'))],
        );
      }
      final theme = Theme.of(context);
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 540),
          // Dialog supplies the real safe space after system/IME insets. In
          // very short space every control and every result remains reachable
          // by one scroll view; no fixed chrome can exhaust a flex height.
          child: CustomScrollView(
            key: const ValueKey('dictionary-compact-scroll'),
            shrinkWrap: true,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 0),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Dictionary',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: onClose,
                        icon: const Icon(Icons.close),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverToBoxAdapter(child: query),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverToBoxAdapter(child: tabs),
              ),
              if (loading)
                const SliverToBoxAdapter(child: LinearProgressIndicator()),
              if (itemCount == 0)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Text(emptyMessage, textAlign: TextAlign.center),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => index.isOdd
                          ? const Divider()
                          : itemBuilder(context, index ~/ 2),
                      childCount: itemCount * 2 - 1,
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                sliver: SliverToBoxAdapter(child: footer),
              ),
            ],
          ),
        ),
      );
    },
  );
}
