// See https://kit.svelte.dev/docs/types#app
// for information about these interfaces
declare global {
	namespace App {
		// interface Error {}
		interface Locals {
			supabase: import('@supabase/supabase-js').SupabaseClient<
				import('#lib/core/database.ts').AppDatabase
			>;
			getSession: () => Promise<import('@supabase/supabase-js').Session | null>;
		}
		interface PageData {
			session?: import('@supabase/supabase-js').Session | null;
		}
		interface PageState {
			/// The back target a page saved for this history entry (`referrer_back.svelte.ts`).
			back?: { target: import('#lib/util/back_target.ts').BackTarget; pop: boolean };
			/// History entries the page pushed over its own (a park's opened preview); the back link steps over them.
			stacked?: number;
			/// The parks index's list view was opened from its map, so Map goes back rather than forward.
			fromMap?: boolean;
			/// Explore's selected item (`<layer>:<id>`), pushed so back closes its card first.
			exploreSel?: string;
			/// The route page was opened from the Explore view its back link names, so the link goes back in history.
			routeBackPops?: boolean;
		}
		// interface Platform {}
	}
}

export {};
