import { setUnit, setWeightUnit } from '../format/units.svelte';
import { setMapStyle } from '../routes/map-style.svelte';
import { putModalityChoices } from '../stores/modality_visibility.svelte';
import { setUndoWindowS } from '../stores/undo.svelte';
import { shellSettings, type LoadedSettings } from './settings_overlay';

/// Put the loaded settings on the app-wide signals every open view reads,
/// the Gym and Nutrition switches the sidebar follows among them.
/// The one place that does: the root layout at sign-in, Waiting for you
/// after a setting is approved or undone (decisions § 3330), and a tab told
/// by another that a setting changed (decisions § 3559).
export function applyShellSettings(settings: LoadedSettings, columnUnit?: string | null): void {
	const shell = shellSettings(settings, columnUnit);
	setMapStyle(shell.mapStyle);
	setUnit(shell.distanceUnit);
	setWeightUnit(shell.weightUnit);
	setUndoWindowS(shell.undoWindowS);
	putModalityChoices(settings);
}
