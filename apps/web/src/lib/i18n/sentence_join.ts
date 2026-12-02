// `common.sentencePair` supplies the full stop between two sentences, so a
// first sentence that brings its own ("Course removed.") would end in two
// (decisions § 2714). Strip one trailing full stop, Latin or ideographic,
// before joining; a "?" or "!" carries meaning and stays. The phone does the
// same in apps/mobile_android/lib/l10n/sentence_join.dart.
export function withoutFinalStop(text: string): string {
	return text.replace(/[.。]$/u, '');
}
