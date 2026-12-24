export const FORM_PARTS = [
	'text-field',
	'select-field',
	'textarea-field',
	'checkbox-card',
	'radio-group',
	'switch-row'
] as const;

export const FORM_SCHEMES = ['light', 'dark'] as const;

export type FormPart = (typeof FORM_PARTS)[number];
export type FormScheme = (typeof FORM_SCHEMES)[number];

export const formBaselineName = (part: FormPart, scheme: FormScheme) => `${part}-${scheme}.png`;
