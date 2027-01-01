import type { MessageKey } from '../i18n/messages';

/// A kind of run, walk or ride this app has a word for.
export type Discipline =
	| 'bmx'
	| 'commute'
	| 'cyclocross'
	| 'downhill'
	| 'easyWalk'
	| 'ebike'
	| 'gravel'
	| 'handcycle'
	| 'indoor'
	| 'mixed'
	| 'mountain'
	| 'obstacle'
	| 'recumbent'
	| 'road'
	| 'rucking'
	| 'speedWalk'
	| 'swimrun'
	| 'track'
	| 'trail'
	| 'transition'
	| 'treadmill'
	| 'ultra'
	| 'virtual'
	| 'wheelchair';

/// FIT `sub_sport` names, as the importer stores them in
/// `runs.metadata.sub_sport`, that a run, walk, hike or ride can carry. The
/// activity is shown beside the word, so every indoor one is just "Indoor".
const BY_SUB_SPORT = new Map<unknown, Discipline>([
	['bike_to_run_transition', 'transition'],
	['bmx', 'bmx'],
	['casual_walking', 'easyWalk'],
	['commuting', 'commute'],
	['cyclocross', 'cyclocross'],
	['downhill', 'downhill'],
	['e_bike_enduro', 'ebike'],
	['e_bike_fitness', 'ebike'],
	['e_bike_mountain', 'ebike'],
	['gravel_cycling', 'gravel'],
	['hand_cycling', 'handcycle'],
	['indoor_cycling', 'indoor'],
	['indoor_hand_cycling', 'handcycle'],
	['indoor_running', 'indoor'],
	['indoor_walking', 'indoor'],
	['indoor_wheelchair_run', 'wheelchair'],
	['indoor_wheelchair_walk', 'wheelchair'],
	['mixed_surface', 'mixed'],
	['mountain', 'mountain'],
	['mountain_downhill', 'downhill'],
	['mountain_enduro', 'mountain'],
	['obstacle', 'obstacle'],
	['recumbent', 'recumbent'],
	['road', 'road'],
	['rucking', 'rucking'],
	['run_to_bike_transition', 'transition'],
	['speed_walking', 'speedWalk'],
	['spin', 'indoor'],
	['street', 'road'],
	['swim_run', 'swimrun'],
	['swim_to_bike_transition', 'transition'],
	['track', 'track'],
	['track_cycling', 'track'],
	['trail', 'trail'],
	['treadmill', 'treadmill'],
	['ultra', 'ultra'],
	['virtual_activity', 'virtual'],
]);

/// Null for a value with no word here: the page shows nothing, never the code.
export function runDiscipline(subSport: unknown): Discipline | null {
	return BY_SUB_SPORT.get(subSport) ?? null;
}

/// The catalogue key of a word. Three are a route's surface, named as it is.
export function disciplineKey(word: Discipline): MessageKey {
	return word === 'road' || word === 'trail' || word === 'mixed'
		? `routeSurface.${word}`
		: `discipline.${word}`;
}
