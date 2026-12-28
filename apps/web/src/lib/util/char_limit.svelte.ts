import { m } from '#lib/i18n/store.svelte.ts';
import { showToast } from '#lib/stores/toast.svelte.ts';
import { charCount } from './char_limit.ts';

type TextField = HTMLInputElement | HTMLTextAreaElement;

let nextId = 0;

/// Where the note goes: after the field, or after the row it sits in, so a
/// composer's Send button is not pushed aside.
function noteHost(field: TextField): Element {
	let host: Element = field;
	while (host.parentElement) {
		const style = getComputedStyle(host.parentElement);
		if (!style.display.endsWith('flex') || !style.flexDirection.startsWith('row')) break;
		host = host.parentElement;
	}
	return host;
}

/// Holds a field to `max` characters as the server counts them, in place of
/// `maxlength`: `{@attach charLimit(120, () => title)}`. Nothing is cut. Over
/// the limit the field is invalid, which stops its form submitting, and a note
/// under it gives the count. A save that no form validates also calls
/// `refuseTooLong`.
export function charLimit(max: number, read: () => string | null | undefined) {
	return (field: TextField) => {
		const id = `char-limit-${nextId++}`;
		$effect(() => {
			const count = charCount(read());
			if (count <= max) return;
			const message = m('common.textTooLong', { count, max });
			const note = document.createElement('span');
			note.id = id;
			note.className = 'char-limit-note';
			note.dataset.testid = 'char-limit-note';
			note.setAttribute('role', 'status');
			note.textContent = message;
			noteHost(field).after(note);
			field.setCustomValidity(message);
			const invalidBefore = field.getAttribute('aria-invalid');
			const describedBefore = field.getAttribute('aria-describedby');
			field.setAttribute('aria-invalid', 'true');
			field.setAttribute('aria-describedby', describedBefore ? `${describedBefore} ${id}` : id);
			return () => {
				note.remove();
				field.setCustomValidity('');
				if (invalidBefore === null) field.removeAttribute('aria-invalid');
				else field.setAttribute('aria-invalid', invalidBefore);
				if (describedBefore === null) field.removeAttribute('aria-describedby');
				else field.setAttribute('aria-describedby', describedBefore);
			};
		});
	};
}

/// True, with a toast saying why, when any text is over its limit. For a save
/// that runs outside a validated form.
export function refuseTooLong(...fields: [text: string | null | undefined, max: number][]): boolean {
	for (const [text, max] of fields) {
		const count = charCount(text);
		if (count > max) {
			showToast(m('common.textTooLong', { count, max }), 'error');
			return true;
		}
	}
	return false;
}
