/// Send the finished video while the line it shows is still the run's. Once
/// that line is another, the video is dropped and made again from the new one,
/// which the dialog shows as it shows any video being made; once there is no
/// line to use, the page has said so and the video is only dropped.
export type VideoLineCheck = 'unchanged' | 'replaced' | 'stopped';

export async function sendVideo(
	check: () => Promise<VideoLineCheck>,
	act: {
		/// Whether this video is still the one in the dialog.
		current: () => boolean;
		send: () => Promise<void>;
		drop: () => void;
		remake: () => void;
	},
): Promise<void> {
	const line = await check();
	if (!act.current()) return;
	if (line === 'unchanged') return act.send();
	act.drop();
	if (line === 'replaced') act.remake();
}
