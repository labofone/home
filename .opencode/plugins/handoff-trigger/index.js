// Pre-compaction handoff trigger for OpenCode v2.4.1.
//
// Registers two session hooks:
//   compaction - runs before the checkpoint summary. Creates the branch-scoped
//                handoff scaffold when the branch has pending work, and tells
//                the summarizer which facts must survive.
//   context    - runs before the next agent-loop model call. Injects the
//                reminder once per session so the agent fills and commits the
//                handoff instead of continuing from the summary alone.
//
// Both hooks are best-effort: a failure is logged and never blocks compaction
// or the model call. The plugin uses ctx.location.directory because the hook is
// scoped to this project's location; it does not write into another project's
// session.

import { createHandoff, reminderFor, summaryInstruction } from "./lib.js";

const PLUGIN_ID = "harness.handoff-trigger";

function warn(error) {
  console.warn(`[${PLUGIN_ID}] ${error instanceof Error ? error.message : String(error)}`);
}

export default {
  id: PLUGIN_ID,

  async setup(ctx) {
    if (!ctx?.session || typeof ctx.session.hook !== "function") return;

    // The reminder is in-memory because it is only useful between this
    // compaction and the next request. The handoff file is the durable signal.
    const pending = new Map();
    // An older runtime may omit sessionID from the compaction event; keep one
    // fallback so the reminder is still delivered to the next model call.
    let fallback = null;

    try {
      await ctx.session.hook("compaction", (event) => {
        try {
          const result = createHandoff({ directory: ctx.location?.directory, now: new Date() });
          const instruction = summaryInstruction(result);
          if (instruction && Array.isArray(event.system)) {
            event.system.push({ type: "text", text: instruction });
          }
          const reminder = reminderFor(result);
          if (reminder) {
            if (event.sessionID) pending.set(event.sessionID, reminder);
            else fallback = reminder;
          }
        } catch (error) {
          warn(error);
        }
      });

      await ctx.session.hook("context", (event) => {
        try {
          const keyed = event.sessionID ? pending.get(event.sessionID) : undefined;
          const reminder = keyed ?? fallback;
          if (!reminder) return;
          if (keyed) pending.delete(event.sessionID);
          fallback = null;
          if (Array.isArray(event.system)) {
            event.system.push({ type: "text", text: reminder });
          }
        } catch (error) {
          warn(error);
        }
      });
    } catch (error) {
      // An older runtime without the V2 hook names must load the plugin and
      // keep working; the observable triggers remain the fallback.
      warn(error);
    }
  },
};
