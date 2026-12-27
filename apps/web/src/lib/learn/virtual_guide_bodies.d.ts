declare module 'virtual:learn-guide-bodies' {
	const loaders: Record<string, () => Promise<Record<string, import('svelte').Component>>>;
	export default loaders;
}
