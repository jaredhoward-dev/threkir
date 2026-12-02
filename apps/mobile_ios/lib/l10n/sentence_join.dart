/// `commonSentencePair` supplies the full stop between two sentences, so a
/// first sentence that brings its own ("Course removed.") would end in two
/// (decisions § 2714). Strips one trailing full stop, Latin or ideographic,
/// before joining; a "?" or "!" carries meaning and stays. Web does the same
/// in apps/web/src/lib/i18n/sentence_join.ts.
String withoutFinalStop(String text) => text.replaceFirst(RegExp(r'[.。]$'), '');
