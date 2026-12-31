import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:marionette_flutter/src/binding/marionette_control_kind.dart';
import 'package:marionette_flutter/src/binding/marionette_configuration.dart';
import 'package:marionette_flutter/src/services/hit_test_utils.dart';

/// Finds and extracts interactive elements from the Flutter widget tree.
class ElementTreeFinder {
  const ElementTreeFinder(this.configuration);

  final MarionetteConfiguration configuration;

  static final _placeholder =
      String.fromCharCode(PlaceholderSpan.placeholderCodeUnit);

  /// Returns a list of interactive elements from the current widget tree.
  ///
  /// When [startElement] is given, only that element and its subtree are
  /// walked; it defaults to the app's root element. Callers scoping by
  /// `ancestor_keys` resolve the start element with
  /// `WidgetFinder.resolveScopeRoot`, which is also where a missing scope key
  /// fails loud — this class stays deliberately unaware of matchers.
  ///
  /// [compaction] reduces the per-element payload further (see
  /// [CompactionMode]). [CompactionMode.compact] can also leave out an element
  /// whose only content is an icon-font glyph, text made only of Unicode
  /// private-use characters. A key or a Semantics identifier keeps the
  /// element listed; an `Icon`'s `semanticLabel` is reported by its
  /// `Semantics` wrapper.
  /// [compaction] overrides [MarionetteConfiguration.compaction] in both
  /// directions; pass null to use the app's configured default.
  List<Map<String, dynamic>> findInteractiveElements({
    Element? startElement,
    CompactionMode? compaction,
  }) {
    final elements = <Map<String, dynamic>>[];
    final rootElement = startElement ?? WidgetsBinding.instance.rootElement;

    if (rootElement != null) {
      _visitElement(
        rootElement,
        elements,
        compaction: compaction ?? configuration.compaction,
      );
    }

    return elements;
  }

  void _visitElement(
    Element element,
    List<Map<String, dynamic>> result, {
    required CompactionMode compaction,
  }) {
    final widget = element.widget;
    final stops = configuration.shouldStopAtElement(element);
    final entry = _extractElementData(
      element,
      widget,
      compaction: compaction,
      collapsesSubtree: stops,
    );

    if (entry != null) {
      result.add(entry.data);
    }

    if (stops) {
      // A toggle below whose state the entry did not take is listed on its
      // own, or no output would carry its state.
      if (!(entry?.wroteToggleState ?? false)) {
        _listNestedToggles(element, result, compaction: compaction);
      }
      return;
    }

    element.visitChildren((child) {
      _visitElement(child, result, compaction: compaction);
    });
  }

  /// The element's entry, and whether this method wrote the state of the one
  /// toggle at or below the element into the entry.
  ({Map<String, dynamic> data, bool wroteToggleState})? _extractElementData(
    Element element,
    Widget widget, {
    required CompactionMode compaction,
    required bool collapsesSubtree,
  }) {
    // Only process elements with render objects
    final renderObject = element.renderObject;
    if (renderObject == null) {
      return null;
    }

    // Check if this is an interactive or meaningful widget
    final isInteractive = configuration.isElementInteractive(element);
    final text = configuration.extractTextFromWidget(element);
    // Discovery-only Semantics fallback: if the standard matcher path yielded
    // no text, surface explicit accessibility annotations so agents can read
    // content rendered via inline-span trees, custom painters, or third-party
    // rich-text packages. Kept separate from extractTextFromWidget so that
    // TextMatcher (tap/scroll_to/enter_text) is not affected — otherwise a
    // Semantics(label: 'Save', child: ElevatedButton(...)) wrapper would
    // shadow the inner button.
    final compact = compaction == CompactionMode.compact;
    final discoverableText = switch (text ??
        _extractSemanticsText(widget) ??
        (isInteractive && collapsesSubtree
            ? _extractMergedLabel(element)
            : null)) {
      final found? when compact && _isIconGlyph(found) => null,
      final found => found,
    };
    final keyValue = _extractKeyValue(widget.key);
    final identifierValue = _extractIdentifier(widget);

    if (!isInteractive &&
        discoverableText == null &&
        keyValue == null &&
        identifierValue == null) {
      return null;
    }

    // Only return widgets that can be hit
    if (!isElementHittable(element)) {
      return null;
    }

    final properties = DiagnosticPropertiesBuilder();
    widget.debugFillProperties(properties);
    // Keep only primitive-valued properties, dropping the object blobs
    // (ButtonStyle, TextStyle, InputDecoration, Color, controllers, FocusNode)
    // and callbacks that dominate the payload. Filtering by value type —
    // rather than by DiagnosticsNode subtype — is necessary because widgets are
    // inconsistent: e.g. TextField declares `enabled`/`obscureText` as generic
    // DiagnosticsProperty<bool> while ElevatedButton uses FlagProperty. Exact
    // retained fields therefore vary per widget.
    final data = Map<String, Object>.fromEntries(
      properties.properties
          .where((p) =>
              p.name != null &&
              p.value != null &&
              _isPrimitive(p.value) &&
              !(compact && _isCompactNoise(p)) &&
              !(compact &&
                  p.value is String &&
                  _isIconGlyph(p.value! as String)))
          .map(
            (p) => MapEntry(p.name!, p.value.toString()),
          ),
    );

    data['type'] = widget.runtimeType.toString();

    if (keyValue != null) {
      data['key'] = keyValue;
    }

    if (identifierValue != null) {
      data['identifier'] = identifierValue;
    }

    if (discoverableText != null) {
      data['text'] = discoverableText;
      // `Text` also declares its string as `data`, so an element would carry
      // the same words twice.
      if (compact && data['data'] == discoverableText) {
        data.remove('data');
      }
    }

    // The InputDecoration blob never survives the primitive filter, but it
    // carries a keyless text field's only human-readable handle (`text` holds
    // the entered value, empty for a blank field). Surface the label/hint so
    // such fields stay identifiable. TextFormField has no public `decoration`,
    // so its label is read off the TextField it builds.
    final label =
        configuration.fieldLabelFor(element) ?? _extractFieldLabel(element);
    if (label != null) {
      data['label'] = label;
    }

    // Unlike Switch, most toggles (Checkbox, Radio, the *ListTile variants, the
    // Cupertino controls) declare none of their state as diagnostics, so
    // without this a checked box looks like an empty one. Only an element that
    // owns its toggle reports it: a built-in or typed toggle or toggle tile,
    // or an interactive app widget the app stops traversal at that holds
    // exactly one toggle. A text field, button or GestureDetector must not claim the
    // state of a checkbox inside it, and a value the widget declares itself
    // wins.
    var wroteToggleState = false;
    if (isInteractive &&
        (_isToggle(element) || configuration.shouldAppStopAtElement(element))) {
      final toggle = _findToggleState(element);
      if (toggle != null) {
        // A tristate checkbox's indeterminate "mixed" state is a `null`
        // value, reported as the string 'null' — neither checked nor
        // unchecked. A radio's own `value` is the option it stands for, so
        // whether it is the chosen one is reported as `selected`.
        final key = toggle.isRadio ? 'selected' : 'value';
        if (!data.containsKey(key)) {
          data[key] = '${toggle.value}';
          wroteToggleState = true;
        }
      }
    }

    // Get position and size if available
    if (renderObject is RenderBox && renderObject.hasSize) {
      try {
        final offset = renderObject.localToGlobal(Offset.zero);
        final size = renderObject.size;
        // Logical pixels, and the agent uses them to reason about position and
        // to tap by coordinate — neither needs the sixteen significant digits a
        // double prints (`411.42857142857144`).
        data['bounds'] = compact
            ? {
                'x': offset.dx.round(),
                'y': offset.dy.round(),
                'width': size.width.round(),
                'height': size.height.round(),
              }
            : {
                'x': offset.dx,
                'y': offset.dy,
                'width': size.width,
                'height': size.height,
              };
      } catch (_) {
        // Ignore if we can't get bounds
      }
    }

    // Check visibility. Every element in the list is on screen in the ordinary
    // case, so in compact mode this is reported only when it is not — absence
    // means visible, and the exception stays impossible to miss.
    final visible = _isElementVisible(element);
    if (!compact || !visible) {
      data['visible'] = visible;
    }

    return (data: data, wroteToggleState: wroteToggleState);
  }

  /// The label or hint of a `TextField`, or of the `TextField` a
  /// `TextFormField` builds; null for anything else.
  static String? _extractFieldLabel(Element element) {
    final widget = element.widget;
    TextField? field = widget is TextField ? widget : null;
    if (field == null && widget is TextFormField) {
      void visit(Element child) {
        if (field != null) return;
        final inner = child.widget;
        if (inner is TextField) {
          field = inner;
          return;
        }
        child.visitChildren(visit);
      }

      element.visitChildren(visit);
    }
    final label = field?.decoration?.labelText ?? field?.decoration?.hintText;
    return label == null || label.isEmpty ? null : label;
  }

  /// The state of the one toggle at or below [element], read off its
  /// [ToggleableStateMixin] — the state every Material and Cupertino checkbox,
  /// switch and radio is built on. For a radio its `value` already says
  /// whether it is selected, whether the app uses a `RadioGroup` or the
  /// deprecated `groupValue`; the widget alone cannot tell with a
  /// `RadioGroup`, which Flutter 3.27 lacks. Null when there is no toggle or
  /// more than one.
  ({bool? value, bool isRadio})? _findToggleState(Element element) {
    final found = <({bool? value, bool isRadio})>[];
    void visit(Element child, bool inRadio) {
      if (found.length > 1) return;
      final inner = child.widget;
      final isRadio = inRadio ||
          inner is Radio ||
          inner is RadioListTile ||
          inner is CupertinoRadio ||
          configuration.controlKindFor(child) == MarionetteControlKind.radio;
      if (child is StatefulElement && child.state is ToggleableStateMixin) {
        final state = child.state as ToggleableStateMixin;
        found.add((value: state.value, isRadio: isRadio));
        return;
      }
      child.visitChildren((grandchild) => visit(grandchild, isRadio));
    }

    visit(element, false);
    return found.singleOrNull;
  }

  /// Adds each toggle below [element] to [result], in tree order.
  void _listNestedToggles(
    Element element,
    List<Map<String, dynamic>> result, {
    required CompactionMode compaction,
  }) {
    void visit(Element child) {
      final inner = child.widget;
      if (_isToggle(child)) {
        final toggleEntry = _extractElementData(
          child,
          inner,
          compaction: compaction,
          collapsesSubtree: configuration.shouldStopAtElement(child),
        );
        if (toggleEntry != null) {
          result.add(toggleEntry.data);
        }
        return;
      }
      child.visitChildren(visit);
    }

    element.visitChildren(visit);
  }

  /// Whether [element] is a built-in toggle or one an integration or the app
  /// classifies as a toggle or radio.
  bool _isToggle(Element element) {
    return _isBuiltInToggle(element.widget) ||
        switch (configuration.controlKindFor(element)) {
          MarionetteControlKind.toggle || MarionetteControlKind.radio => true,
          MarionetteControlKind.textField || null => false,
        };
  }

  static bool _isBuiltInToggle(Widget widget) {
    return switch (widget) {
      Checkbox() ||
      CheckboxListTile() ||
      CupertinoCheckbox() ||
      CupertinoRadio() ||
      CupertinoSwitch() ||
      Radio() ||
      RadioListTile() ||
      Switch() ||
      SwitchListTile() =>
        true,
      _ => false,
    };
  }

  /// Whether [value] is a primitive worth keeping in the property dump.
  static bool _isPrimitive(Object? value) =>
      value is bool || value is num || value is String || value is Enum;

  /// Properties that survive the primitive filter but say nothing an agent can
  /// act on: they describe how text or gestures are laid out and rendered, and
  /// no interaction tool reads them (`tap`/`enter_text`/`scroll_to`/`swipe`
  /// match on key, identifier, text, type or coordinates). They are also the
  /// ones that dominate what is left once the object blobs are gone — every
  /// `Text` in a list carries several of them.
  static const _renderingDetails = {
    'startBehavior',
    'textAlign',
    'textDirection',
    'softWrap',
    'overflow',
    'textWidthBasis',
  };

  /// Text-style primitives that leak into a `Text` element unprefixed, because
  /// `Text` forwards its `style` to the same [DiagnosticPropertiesBuilder]. The
  /// rest of `TextStyle` is object-valued and never survives the primitive
  /// filter, so only these need naming.
  static const _textStylePrimitives = {
    'inherit',
    'family',
    'size',
    'letterSpacing',
    'height',
    'baseline',
    'leadingDistribution',
  };

  /// [DiagnosticsNode.isFiltered] is what the widget inspector hides a
  /// property by: a value equal to the declared default, or a flag with no
  /// description for its current value (a button's `enabled: true`).
  static bool _isCompactNoise(DiagnosticsNode property) =>
      property.isFiltered(DiagnosticLevel.info) ||
      _renderingDetails.contains(property.name) ||
      _textStylePrimitives.contains(property.name);

  /// Whether [text] is made only of Unicode private-use code points, as the
  /// glyph an `Icon` renders from an icon font is. It reads as an empty string
  /// and no agent can match it; an icon's `semanticLabel` is reported by the
  /// `Semantics` widget `Icon` wraps it in.
  static bool _isIconGlyph(String text) =>
      text.isNotEmpty && text.runes.every(_isPrivateUse);

  // Unicode block names from
  // https://www.unicode.org/Public/UCD/latest/ucd/Blocks.txt. `last` is the
  // final private-use code point rather than the block end: the last two code
  // points of every plane are noncharacters.
  static const _privateUseArea = (first: 0xE000, last: 0xF8FF);
  static const _supplementaryPrivateUseAreaA = (first: 0xF0000, last: 0xFFFFD);
  static const _supplementaryPrivateUseAreaB = (
    first: 0x100000,
    last: 0x10FFFD,
  );

  static const _privateUseAreas = [
    _privateUseArea,
    _supplementaryPrivateUseAreaA,
    _supplementaryPrivateUseAreaB,
  ];

  static bool _isPrivateUse(int rune) =>
      _privateUseAreas.any((area) => rune >= area.first && rune <= area.last);

  String? _extractKeyValue(Key? key) {
    if (key is ValueKey<String>) {
      return key.value;
    }
    return null;
  }

  /// Extracts the accessibility `identifier` from a `Semantics` widget.
  ///
  /// Unlike `label`/`value` (see [_extractSemanticsText]), the `identifier` is
  /// a unique, machine-readable handle that lives only on the `Semantics`
  /// widget, so it is both surfaced for discovery here and consulted by the
  /// matcher path (see `IdentifierMatcher`). Returns null when the widget is
  /// not a `Semantics` or carries no identifier, keeping the output quiet by
  /// default.
  static String? _extractIdentifier(Widget widget) {
    if (widget is! Semantics) return null;
    final identifier = widget.properties.identifier;
    if (identifier == null || identifier.isEmpty) return null;
    return identifier;
  }

  /// Discovery-only fallback: extracts the accessibility annotation from a
  /// `Semantics` widget.
  ///
  /// Combines `label`, `value` and the control state (`toggled`, `checked`,
  /// `selected`, `mixed`, `expanded`) the way screen readers announce them
  /// (`'label: value: on'`) so widgets that set several fields keep their
  /// dynamic state in the discovery output instead of dropping one when
  /// another is also present. Falls back to whichever field is non-empty when
  /// only one is set, and returns null when none carries content.
  ///
  /// This is intentionally kept out of [MarionetteConfiguration.extractTextFromWidget]
  /// so that [TextMatcher] is not affected by Semantics wrappers — see the
  /// class-level dartdoc on `MarionetteConfiguration` for the rationale.
  static String? _extractSemanticsText(Widget widget) {
    if (widget is! Semantics) return null;
    final label = _semanticsLabel(widget.properties);
    final value = widget.properties.value;
    final hasValue = value != null && value.isNotEmpty;
    final state = _semanticsState(widget.properties);
    // A state alone is not worth an entry: every built-in toggle puts
    // `toggled` or `checked` on a bare `Semantics` wrapper, and the toggle
    // itself already reports that state through `_findToggleState`.
    if (label == null && !hasValue) return null;
    return [
      if (label != null) label,
      if (hasValue) value,
      if (state != null) state,
    ].join(': ');
  }

  /// The state a `Semantics` widget announces as a word, for controls that set
  /// it directly instead of building on [ToggleableStateMixin]: a custom
  /// switch, checkbox, radio, tab or expander.
  ///
  /// The flags are not mutually exclusive: a checked expandable control or a
  /// selected section carries several, so every one of them is reported, in
  /// the order a screen reader announces them.
  static String? _semanticsState(SemanticsProperties properties) {
    final String? valueState;
    if (properties.mixed ?? false) {
      valueState = 'mixed';
    } else if (properties.checked case final checked?) {
      valueState = checked ? 'checked' : 'unchecked';
    } else if (properties.toggled case final toggled?) {
      valueState = toggled ? 'on' : 'off';
    } else {
      valueState = null;
    }
    final states = [
      if (valueState != null) valueState,
      if (properties.expanded case final expanded?)
        expanded ? 'expanded' : 'collapsed',
      if (properties.selected ?? false) 'selected',
    ];
    return states.isEmpty ? null : states.join(': ');
  }

  /// The nonempty `label` of [properties], or the text of its
  /// `attributedLabel`: `Semantics` takes one or the other, never both.
  static String? _semanticsLabel(SemanticsProperties properties) {
    final label = properties.label ?? properties.attributedLabel?.string;
    return label == null || label.isEmpty ? null : label;
  }

  /// A discovery-only label for a control traversal stops at, built from the
  /// text its children show and the explicit `Semantics` labels below it
  /// (such as an `Icon`'s `semanticLabel`), in tree order and joined line by
  /// line. It reads only what [RenderObject.visitChildrenForSemantics]
  /// reaches, which leaves out `ExcludeSemantics` (an `Icon`'s glyph),
  /// `Offstage`, the hidden children of an `IndexedStack` and the like.
  ///
  /// This is a hybrid of the visible text and the accessibility labels, not
  /// what Flutter's accessibility tree announces: a `Text` reports its
  /// visible text, `WidgetSpan` content included, even when its
  /// `semanticsLabel` says something else.
  /// `tap(text:)` still matches each `Text` on its own, so a label merged from
  /// several children, taken from `Semantics` alone or filled with
  /// `WidgetSpan` content does not match.
  /// A control holding an [EditableText] anywhere below it, including below
  /// `Semantics(excludeSemantics: true)`, is a field, whose `text` is its
  /// value rather than the label around it, so it gets none.
  String? _extractMergedLabel(Element element) {
    final root = element.renderObject;
    if (root == null ||
        _findDescendant(element, (widget) => widget is EditableText) != null) {
      return null;
    }

    final reachable = _semanticsReachableFrom(root);
    final labels = <String>[];
    element.visitChildren(
      (child) => _collectLabels(child, reachable, labels),
    );
    return labels.isEmpty ? null : labels.join('\n');
  }

  /// [root] and every render object below it that
  /// [RenderObject.visitChildrenForSemantics] reaches.
  static Set<RenderObject> _semanticsReachableFrom(RenderObject root) {
    final reachable = <RenderObject>{root};
    void collect(RenderObject child) {
      if (reachable.add(child)) child.visitChildrenForSemantics(collect);
    }

    root.visitChildrenForSemantics(collect);
    return reachable;
  }

  /// Adds the labels of [element] and its subtree to [labels] in tree order,
  /// skipping elements whose render object is not in [reachable].
  void _collectLabels(
    Element element,
    Set<RenderObject> reachable,
    List<String> labels,
  ) {
    if (!reachable.contains(element.renderObject)) return;
    if (element.widget
        case Semantics(:final properties, :final excludeSemantics)) {
      if (_semanticsLabel(properties) case final label?) labels.add(label);
      if (excludeSemantics) return;
    }
    final text = configuration.extractTextFromWidget(element);
    if (text == null) {
      element.visitChildren(
        (child) => _collectLabels(child, reachable, labels),
      );
      return;
    }
    final inlineText = _fillPlaceholders(element, text);
    if (inlineText.isNotEmpty) labels.add(inlineText);
  }

  /// Replaces each placeholder a `WidgetSpan` leaves in [text] with the labels
  /// of the widget it embeds. [RichText] builds those widgets as its children,
  /// one per placeholder and in the same order.
  ///
  /// The semantics walk starts again at the [RichText], because a `Text` with
  /// a `semanticsLabel` excludes it, while its visible text is what is read.
  /// What the embedded widgets exclude themselves stays left out.
  String _fillPlaceholders(Element textElement, String text) {
    if (!text.contains(_placeholder)) return text;

    final inlineLabels = <String>[];
    final richText = textElement.widget is RichText
        ? textElement
        : _findDescendant(textElement, (widget) => widget is RichText);
    if (richText case final RenderObjectElement richText) {
      final reachable = _semanticsReachableFrom(richText.renderObject);
      richText.visitChildren((child) {
        final labels = <String>[];
        _collectLabels(child, reachable, labels);
        inlineLabels.add(labels.join(' '));
      });
    }
    final remaining = inlineLabels.iterator;
    return text.replaceAllMapped(
      _placeholder,
      (_) => remaining.moveNext() ? remaining.current : '',
    );
  }

  /// The first element below [element], in tree order, whose widget passes
  /// [test], including one that the semantics walk skips.
  static Element? _findDescendant(
    Element element,
    bool Function(Widget widget) test,
  ) {
    Element? found;
    element.visitChildren(
      (child) =>
          found ??= test(child.widget) ? child : _findDescendant(child, test),
    );
    return found;
  }

  /// Checks if the element is currently visible in the view it is mounted in.
  ///
  /// Measures against that view rather than the first one the platform knows
  /// about: an app driven by the desktop windowing API renders into a view
  /// other than the implicit one, and [RenderObject.localToGlobal] is relative
  /// to the owning view anyway.
  bool _isElementVisible(Element element) {
    final renderObject = element.renderObject;
    if (renderObject == null || !renderObject.attached) {
      return false;
    }

    if (renderObject is RenderBox) {
      if (!renderObject.hasSize) {
        return false;
      }

      final size = renderObject.size;
      if (size.width <= 0 || size.height <= 0) {
        return false;
      }

      try {
        final offset = renderObject.localToGlobal(Offset.zero);
        final view = viewOf(element);
        if (view == null) {
          return true;
        }
        final screenSize = view.physicalSize / view.devicePixelRatio;

        final isOnScreen = offset.dx + size.width >= 0 &&
            offset.dy + size.height >= 0 &&
            offset.dx < screenSize.width &&
            offset.dy < screenSize.height;

        return isOnScreen;
      } catch (_) {
        return true;
      }
    }

    return true;
  }
}
