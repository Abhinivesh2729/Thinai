import 'package:flutter/widgets.dart';

/// [en] or [ta] by the app's language. The skill pages carry their own few
/// strings this way so each skill's wording sits beside the skill.
String tr(BuildContext context, String en, String ta) =>
    Localizations.maybeLocaleOf(context)?.languageCode == 'ta' ? ta : en;
