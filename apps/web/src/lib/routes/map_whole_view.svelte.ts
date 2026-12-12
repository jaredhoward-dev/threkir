import { buildWholeViewControl, type WholeViewControl } from './map_whole_view.ts';

/// The whole-view button, named by `name` for as long as it is on a map: the
/// name is read in an effect, so a language switch, or any other state it
/// reads, renames the button where it stands.
export function wholeViewControl(id: string, name: () => string, run: () => void): WholeViewControl {
	return buildWholeViewControl(id, name, run, (apply) =>
		$effect.root(() => {
			$effect(apply);
		}),
	);
}
