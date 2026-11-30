import 'package:app_center/apps/app_title_bar.dart';
import 'package:app_center/layout.dart';
import 'package:flutter/gestures.dart'
    show
        Drag,
        DragEndDetails,
        DragStartDetails,
        DragUpdateDetails,
        PointerDeviceKind,
        PointerDownEvent,
        VerticalDragGestureRecognizer;
import 'package:flutter/rendering.dart'
    show HitTestBehavior, HitTestResult, RenderParagraph;
import 'package:material_ui/material_ui.dart';

const _infoBarPadding = 32.0;

/// A page layout to display a single app and its associated actions.
class AppPage extends StatefulWidget {
  const AppPage({
    required this.titleBar,
    required this.actionBar,
    required this.infoBar,
    required this.body,
    this.selectable = false,
    super.key,
  });

  /// [AppTitleBar] to use for the top-most section of the app page.
  final Widget titleBar;

  /// Widget for package-specific actions like install, uninstall, etc.
  final Widget actionBar;

  /// App info bar for app metadata.
  final Widget infoBar;

  /// Extended app description and image content.
  final Widget body;

  /// Whether the page text is selectable as one piece.
  ///
  /// When enabled, the scrollable page content is wrapped in a
  /// [SelectionArea], so that the text of all page sections can be selected
  /// together, and dragging a selection past the viewport edge scrolls the
  /// page. Mouse drags select text; drags that start away from text scroll
  /// the page, see [_BackgroundMouseDrag].
  final bool selectable;

  @override
  State<AppPage> createState() => _AppPageState();
}

class _AppPageState extends State<AppPage> {
  final _scrollController = ScrollController();

  /// Excluded from the tab order, but focusable so that the selection
  /// shortcuts (Ctrl+C, Ctrl+A) keep working while text is selected.
  final _selectionFocusNode = FocusNode(skipTraversal: true);

  /// The page drag driven by a mouse drag that started away from text.
  Drag? _drag;

  @override
  void dispose() {
    _drag = null;
    _scrollController.dispose();
    _selectionFocusNode.dispose();
    super.dispose();
  }

  /// Whether the given position hits text that participates in the page
  /// selection.
  bool _hitsSelectableText(Offset globalPosition) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      globalPosition,
      View.of(context).viewId,
    );
    for (final entry in result.path) {
      if (entry.target case final RenderParagraph paragraph) {
        if (paragraph.registrar != null) return true;
      }
    }
    return false;
  }

  void _handleBackgroundDragStart(DragStartDetails details) {
    assert(_drag == null);
    _drag = _scrollController.position.drag(details, _disposeDrag);
  }

  void _handleBackgroundDragUpdate(DragUpdateDetails details) {
    _drag?.update(details);
  }

  void _handleBackgroundDragEnd(DragEndDetails details) {
    _drag?.end(details);
    assert(_drag == null);
  }

  void _handleBackgroundDragCancel() {
    _drag?.cancel();
  }

  void _disposeDrag() {
    _drag = null;
  }

  @override
  Widget build(BuildContext context) {
    return ResponsiveLayoutBuilder(
      builder: (context) {
        final layout = ResponsiveLayout.of(context);
        final appScrollBehavior = ScrollConfiguration.of(context);

        final Widget sections = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: kPagePadding),
            widget.titleBar,
            const SizedBox(height: kPagePadding),
            widget.actionBar,
            const SizedBox(height: _infoBarPadding),
            const Divider(),
            const SizedBox(height: _infoBarPadding),
            widget.infoBar,
            const SizedBox(height: _infoBarPadding),
            const Divider(),
            const SizedBox(height: _infoBarPadding),
            widget.body,
            const SizedBox(height: kPagePadding),
          ],
        );

        final Widget content = Column(
          children: [
            const SizedBox(height: kPagePadding),
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                child: Center(
                  child: SizedBox(
                    width: layout.totalWidth,
                    // Nested scrollables (e.g. the screenshot gallery) keep
                    // the app's scroll behavior.
                    child: widget.selectable
                        ? ScrollConfiguration(
                            behavior: appScrollBehavior,
                            child: sections,
                          )
                        : sections,
                  ),
                ),
              ),
            ),
          ],
        );

        if (!widget.selectable) {
          // Provides a fallback for keyboard scrolling when focus is not
          // within the scroll view itself, e.g. on the selection area below.
          return PrimaryScrollController(
            controller: _scrollController,
            child: content,
          );
        }

        // Provides a fallback for keyboard scrolling when focus is not within
        // the scroll view itself, e.g. on the selection area below.
        return PrimaryScrollController(
          controller: _scrollController,
          child: ScrollConfiguration(
            // With the mouse among the drag-scroll devices, mouse drags
            // would scroll instead of selecting text. Removing it from this
            // scroll view gives the selection the priority; touch and
            // trackpad keep drag scrolling.
            behavior: appScrollBehavior.copyWith(
              dragDevices: appScrollBehavior.dragDevices.difference(
                const {PointerDeviceKind.mouse},
              ),
            ),
            // Wrapping the scroll view instead of its contents makes the
            // scroll view scroll when a selection is dragged past the
            // viewport edge.
            child: SelectionArea(
              focusNode: _selectionFocusNode,
              child: RawGestureDetector(
                excludeFromSemantics: true,
                behavior: HitTestBehavior.translucent,
                gestures: {
                  _BackgroundMouseDrag:
                      GestureRecognizerFactoryWithHandlers<
                        _BackgroundMouseDrag
                      >(
                        () => _BackgroundMouseDrag(
                          hitsSelectableText: _hitsSelectableText,
                          debugOwner: this,
                        ),
                        (instance) {
                          instance
                            ..onStart = _handleBackgroundDragStart
                            ..onUpdate = _handleBackgroundDragUpdate
                            ..onEnd = _handleBackgroundDragEnd
                            ..onCancel = _handleBackgroundDragCancel;
                        },
                      ),
                },
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A vertical drag recognizer that only engages for mouse pointers that do
/// not hit selectable text, so that such drags scroll the page without
/// competing with the text selection.
///
/// App-wide, the mouse is among the drag-scroll devices. On selectable pages
/// the scroll view itself does not accept mouse drags anymore, so that mouse
/// drags select text; this recognizer brings back mouse drag scrolling for
/// drags that start away from text, like over images or empty space.
class _BackgroundMouseDrag extends VerticalDragGestureRecognizer {
  _BackgroundMouseDrag({
    required this.hitsSelectableText,
    super.debugOwner,
  });

  /// Checks whether a drag starting at the given global position would hit
  /// selectable text.
  final bool Function(Offset globalPosition) hitsSelectableText;

  @override
  void addPointer(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        hitsSelectableText(event.position)) {
      return;
    }
    super.addPointer(event);
  }
}
