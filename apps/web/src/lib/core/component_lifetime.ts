import { onDestroy } from 'svelte';

/// An `AbortSignal` that aborts when the calling component is destroyed. Call
/// it during component init, like `onDestroy` itself.
///
/// An async `onMount` keeps running after the component is gone: a page torn
/// down while it awaits its first load still reaches the lines after the
/// `await`, opens its realtime channel or starts its poll, and nothing tears
/// them down, because `onDestroy` already ran and found nothing to clean up.
/// Check `signal.aborted` after each `await` that precedes such a side effect.
/// decisions § 2722.
export function componentLifetime(): AbortSignal {
	const controller = new AbortController();
	onDestroy(() => controller.abort());
	return controller.signal;
}
