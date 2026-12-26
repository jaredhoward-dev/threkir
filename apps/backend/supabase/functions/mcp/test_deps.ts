/// The fake McpDeps the connector's suites start from: every required read
/// answers nothing, the session is live, every call is allowed and no tool
/// flag is on. A suite passes only what it tests in `over`, so a new required
/// dependency is added here once rather than in every file.

import type { McpDeps } from './handler.ts';
import { NO_TOOL_FLAGS } from './tool_flags.ts';

export const TEST_RESOURCE = 'https://ref.supabase.co/functions/v1/mcp';

export function testDeps(over: Partial<McpDeps> = {}): McpDeps {
  return {
    enabled: true,
    resource: TEST_RESOURCE,
    allowedOrigins: [],
    checkSession: () => Promise.resolve('live'),
    readToolFlags: () => Promise.resolve(NO_TOOL_FLAGS),
    spendToolCall: () => Promise.resolve({ allowed: true }),
    recordToolCall: () => Promise.resolve(),
    readConsentPage: () => Promise.resolve(4),
    listRecentRuns: () => Promise.resolve([]),
    hiddenRunCounts: () => Promise.resolve([]),
    markedDoneWorkouts: () => Promise.resolve([]),
    handEnteredRuns: () => Promise.resolve(new Set<string>()),
    getRun: () => Promise.resolve(null),
    getRunLaps: () => Promise.resolve([]),
    runMotion: () => Promise.resolve(new Map()),
    readTrainingPrefs: () => Promise.resolve(null),
    listPlans: () => Promise.resolve([]),
    listPlanWorkouts: () => Promise.resolve([]),
    listPersonalRecords: () => Promise.resolve([]),
    listWorkoutSessions: () => Promise.resolve([]),
    getWorkoutSession: () => Promise.resolve(null),
    ownSessionPlanTitles: () => Promise.resolve(new Map()),
    listSessionPlans: () => Promise.resolve([]),
    getSessionPlan: () => Promise.resolve(null),
    gym: {
      readTrainingPrefs: () => Promise.resolve(null),
      listGymWorkouts: () => Promise.resolve([]),
      listGymRoutines: () => Promise.resolve([]),
    },
    ...over,
  };
}
