import type { MessageKey } from '../i18n/messages';

/// The name of each setting a device's own bag can hold. What is not here (the
/// push subscription, the safety nudge's time stamp, a key a newer app writes)
/// is never listed or counted: a row nobody can read is not one to offer.
/// `device_pref_names.test.ts` reads the registry in docs/backend/settings.md.
export const DEVICE_PREF_NAMES = {
	voice_feedback_enabled: 'settingsDevices.keyVoiceFeedback',
	voice_feedback_interval_km: 'settingsDevices.keyVoiceInterval',
	voice_cue_types: 'prefs.voiceCueTypes',
	haptic_feedback_enabled: 'settingsDevices.keyHapticFeedback',
	keep_screen_on: 'settingsDevices.keyKeepScreenOn',
	dim_screen_while_recording: 'settingsDevices.keyDimScreen',
	auto_live_share: 'settingsDevices.keyAutoLiveShare',
	preferred_unit: 'settingsDevices.keyPreferredUnit',
	default_activity_type: 'settingsDevices.keyDefaultActivity',
	map_style: 'settingsDevices.keyMapStyle',
	units_pace_format: 'settingsDevices.keyPaceFormat',
} as const satisfies Record<string, MessageKey>;

export type DevicePref = keyof typeof DEVICE_PREF_NAMES;

export function isDevicePref(key: string): key is DevicePref {
	return Object.hasOwn(DEVICE_PREF_NAMES, key);
}
