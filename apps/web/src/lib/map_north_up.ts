import type * as maplibregl from 'maplibre-gl';

// Every map on the control stack stays north-up (decisions § 2890). The stack
// carries no compass, so a map a two-finger twist or a right-drag had turned
// would have no way back; Explore never showed one either (`showCompass:
// false`), so the maps agree by taking rotation and pitch away rather than by
// each growing a reset button.
export type NorthUpMap = {
	dragRotate: Pick<maplibregl.Map['dragRotate'], 'disable'>;
	touchZoomRotate: Pick<maplibregl.Map['touchZoomRotate'], 'disableRotation'>;
	touchPitch: Pick<maplibregl.Map['touchPitch'], 'disable'>;
	keyboard: Pick<maplibregl.Map['keyboard'], 'disableRotation'>;
};

export function lockNorthUp<M extends NorthUpMap>(map: M): M {
	map.dragRotate.disable();
	map.touchZoomRotate.disableRotation();
	map.touchPitch.disable();
	map.keyboard.disableRotation();
	return map;
}
