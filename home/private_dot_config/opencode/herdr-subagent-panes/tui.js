// Opens each OpenCode V2 subagent session in its own Herdr pane and reports
// that subagent's working/blocked/idle state for the pane.
//
// Ownership: a normal pane opens panes for children of its root session. A pane
// that this plugin opened (HERDR_SUBAGENT_SESSION set) opens panes for children
// of its own session. So each nested level is opened exactly once.
//
// Child panes turn off the herdr TUI hook (herdr.opencode.session-selection)
// through OPENCODE_CLI_CONFIG_CONTENT, because that hook reports the root
// session's state. This plugin reports the child session's state instead.
//
// A pane closes when its subagent has been idle for closeAfterIdleSeconds. This
// only stops the TUI in the pane; the session stays. If the subagent starts
// again (a follow-up from the parent), its pane opens again.
//
// Options (cli.json):
// - placement: "tab" (default) puts subagents in "agents" tabs in the parent's
//   workspace. "split" puts the first maxPanes beside the parent, then tabs.
// - maxPanes (default 4): panes beside the parent with placement "split".
// - maxPanesPerTab (default 6): panes per agents tab, then a new tab opens.
// - tabLabel (default "agents").
// - closeAfterIdleSeconds (default 120): 0 keeps panes open.

import { execFile } from "node:child_process";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";

const CHILD_ENV = "HERDR_SUBAGENT_SESSION";
const SOURCE = "viktor:opencode-subagent";
const PLUGIN_DIR = dirname(fileURLToPath(import.meta.url));
// Inline CLI config replaces the plugins array, so list this plugin again.
const CHILD_CLI_CONFIG = JSON.stringify({ plugins: ["-herdr.opencode.session-selection", PLUGIN_DIR] });

function herdr(args) {
  const bin = process.env.HERDR_BIN_PATH || "herdr";
  return new Promise((resolve, reject) => {
    execFile(bin, args, { timeout: 5_000 }, (error, stdout, stderr) => {
      if (error) return reject(new Error(stderr?.trim() || error.message));
      try {
        resolve(JSON.parse(stdout));
      } catch {
        resolve(undefined);
      }
    });
  });
}

function setup(context) {
  if (process.env.HERDR_ENV !== "1" || !process.env.HERDR_PANE_ID) return;

  const options = context.options ?? {};
  const int = (value, fallback, min) => (Number.isInteger(value) && value >= min ? value : fallback);
  const placement = options.placement === "split" ? "split" : "tab";
  const maxPanes = int(options.maxPanes, 4, 1);
  const maxPanesPerTab = int(options.maxPanesPerTab, 6, 1);
  const tabLabel = typeof options.tabLabel === "string" ? options.tabLabel : "agents";
  const closeAfterMs = int(options.closeAfterIdleSeconds, 120, 0) * 1000;
  const ownPane = process.env.HERDR_PANE_ID;
  const ownWorkspace = process.env.HERDR_WORKSPACE_ID;
  const ownChildSession = process.env[CHILD_ENV];

  // A grid is a set of panes with a relative size. A new pane splits the
  // largest one. "wide" grids split into two columns first, then stack.
  // main: beside the parent (placement "split"). tabs: agents tabs.
  const main = { panes: [], capacity: placement === "split" ? maxPanes : 0 };
  let tabs = [];
  // Child sessions of the owner: sessionID -> { pane, timer }. pane is
  // undefined while the pane is closed or still opening.
  const children = new Map();
  let queue = Promise.resolve();
  let warned = false;

  function warn(error) {
    if (warned) return;
    warned = true;
    context.ui.toast.show({
      title: "herdr-subagent-panes",
      message: String(error?.message ?? error),
      variant: "warning",
    });
  }

  function owner() {
    if (ownChildSession) return ownChildSession;
    const route = context.ui.router.current();
    if (route?.type !== "session") return;
    return context.data.session.root(route.sessionID) ?? route.sessionID;
  }

  function largest(grid) {
    return grid.panes.reduce((best, pane) => (!best || pane.size > best.size ? pane : best), undefined);
  }

  async function split(target, direction) {
    const result = await herdr(["pane", "split", target, "--direction", direction, "--no-focus"]);
    const paneID = result?.result?.pane?.pane_id;
    if (!paneID) throw new Error("herdr pane split returned no pane id");
    return paneID;
  }

  // Splits the largest pane in the grid. A pane that is gone fails the split;
  // drop it and try the next one. Returns undefined when the grid is empty.
  async function addToGrid(grid, wide) {
    while (true) {
      const target = largest(grid);
      if (!target) return;
      try {
        const paneID = await split(target.id, wide && target.size >= 1 ? "right" : "down");
        target.size /= 2;
        const pane = { id: paneID, size: target.size };
        grid.panes.push(pane);
        return pane;
      } catch {
        grid.panes = grid.panes.filter((pane) => pane !== target);
      }
    }
  }

  async function newTab() {
    // Without --workspace, herdr uses the workspace the user is looking at.
    const result = await herdr([
      "tab", "create", "--label", tabLabel, "--no-focus",
      ...(ownWorkspace ? ["--workspace", ownWorkspace] : []),
    ]);
    const tabID = result?.result?.tab?.tab_id;
    const rootPane = result?.result?.root_pane?.pane_id;
    if (!tabID || !rootPane) throw new Error("herdr tab create returned no ids");
    const tab = { tabID, panes: [{ id: rootPane, size: 1 }], capacity: maxPanesPerTab };
    tabs.push(tab);
    return tab.panes[0];
  }

  // Forget panes that are gone, for example panes the user closed.
  async function prune() {
    const args = ["pane", "list", ...(ownWorkspace ? ["--workspace", ownWorkspace] : [])];
    const list = await herdr(args).catch(() => undefined);
    const panes = list?.result?.panes;
    if (!Array.isArray(panes)) return;
    const live = new Set(panes.map((pane) => pane.pane_id));
    for (const grid of [main, ...tabs]) grid.panes = grid.panes.filter((pane) => live.has(pane.id));
    tabs = tabs.filter((tab) => tab.panes.length);
    for (const child of children.values()) {
      if (child.pane && !live.has(child.pane)) child.pane = undefined;
    }
  }

  async function place() {
    await prune();
    if (main.panes.length < main.capacity) {
      if (!main.panes.length) {
        const pane = { id: await split(ownPane, "right"), size: 1 };
        main.panes.push(pane);
        return pane;
      }
      const pane = await addToGrid(main, false);
      if (pane) return pane;
    }
    for (const tab of tabs) {
      if (tab.panes.length >= tab.capacity) continue;
      const pane = await addToGrid(tab, true);
      if (pane) return pane;
    }
    return newTab();
  }

  async function open(sessionID) {
    const child = children.get(sessionID);
    if (!child || child.pane) return;
    // The id goes into a shell command line.
    if (!/^[A-Za-z0-9_-]+$/.test(sessionID)) throw new Error(`unexpected session id: ${sessionID}`);
    const pane = await place();
    child.pane = pane.id;
    await herdr([
      "pane",
      "run",
      pane.id,
      `export ${CHILD_ENV}=${sessionID} OPENCODE_CLI_CONFIG_CONTENT='${CHILD_CLI_CONFIG}' && oc -s ${sessionID}`,
    ]);
  }

  async function close(sessionID) {
    const child = children.get(sessionID);
    const paneID = child?.pane;
    if (!paneID) return;
    child.pane = undefined;
    for (const grid of [main, ...tabs]) grid.panes = grid.panes.filter((pane) => pane.id !== paneID);
    await herdr(["pane", "close", paneID]).catch(() => {});
    // Close a tab when its last subagent pane closes.
    for (const tab of tabs.filter((tab) => !tab.panes.length)) {
      await herdr(["tab", "close", tab.tabID]).catch(() => {});
    }
    tabs = tabs.filter((tab) => tab.panes.length);
  }

  // Serialize all layout changes so parallel subagents do not race.
  function enqueue(task) {
    queue = queue.then(task).catch(warn);
  }

  function isChild(sessionID, parentID) {
    if (children.has(sessionID)) return true;
    const parent = parentID ?? context.data.session.get(sessionID)?.parentID;
    return !!parent && parent === owner();
  }

  function track(sessionID) {
    let child = children.get(sessionID);
    if (!child) children.set(sessionID, (child = { pane: undefined, timer: undefined }));
    return child;
  }

  function startChild(sessionID) {
    const child = track(sessionID);
    clearTimeout(child.timer);
    child.timer = undefined;
    enqueue(() => open(sessionID));
  }

  function idleChild(sessionID) {
    const child = children.get(sessionID);
    if (!child || !closeAfterMs) return;
    clearTimeout(child.timer);
    child.timer = setTimeout(() => {
      child.timer = undefined;
      enqueue(() => close(sessionID));
    }, closeAfterMs);
    child.timer.unref?.();
  }

  function handleChildEvent(event) {
    const data = event.data;
    const sessionID = data.sessionID;
    switch (event.type) {
      case "session.created":
        if (isChild(sessionID, data.parentID)) startChild(sessionID);
        break;
      case "session.execution.started":
        if (isChild(sessionID)) startChild(sessionID);
        break;
      case "session.execution.succeeded":
      case "session.execution.interrupted":
        // A failed run stays open, so its blocked state stays visible.
        idleChild(sessionID);
        break;
      case "session.deleted":
        if (children.has(sessionID)) {
          clearTimeout(children.get(sessionID).timer);
          enqueue(async () => {
            await close(sessionID);
            children.delete(sessionID);
          });
        }
        break;
    }
  }

  // State reporting, only in child panes. Herdr ignores reports with an older
  // seq, so reports can go out in parallel.
  let seq = Date.now() * 1000;
  let state = "idle";
  try {
    if (ownChildSession && context.data.session.status(ownChildSession) === "running") state = "working";
  } catch {}
  const blockers = new Set();
  let lastReported;

  function report() {
    const value = blockers.size ? "blocked" : state;
    if (value === lastReported) return;
    lastReported = value;
    herdr([
      "pane", "report-agent", ownPane, "--source", SOURCE, "--agent", "opencode",
      "--state", value, "--seq", String(++seq), "--agent-session-id", ownChildSession,
    ]).catch((error) => {
      lastReported = undefined;
      warn(error);
    });
  }

  function trackState(event) {
    const data = event.data;
    const sessionID = event.type === "form.created" ? data.form?.sessionID : data.sessionID;
    if (sessionID !== ownChildSession) return;
    switch (event.type) {
      case "session.execution.started":
        state = "working";
        break;
      case "session.execution.succeeded":
      case "session.execution.interrupted":
        state = "idle";
        break;
      case "session.execution.failed":
        state = "blocked";
        break;
      case "permission.asked":
        blockers.add(`permission:${data.id}`);
        break;
      case "permission.replied":
        blockers.delete(`permission:${data.requestID}`);
        break;
      case "form.created":
        blockers.add(`form:${data.form.id}`);
        break;
      case "form.replied":
      case "form.cancelled":
        blockers.delete(`form:${data.id}`);
        break;
      default:
        return;
    }
    report();
  }

  if (ownChildSession) report();

  // Keep a child pane on its subagent. In V2, esc in a subagent view goes to
  // the parent session, which would leave the pane showing the main agent.
  // Descendants are allowed, so browsing deeper still works.
  function showsOwnSubtree(sessionID) {
    const seen = new Set();
    for (let id = sessionID; id && !seen.has(id); id = context.data.session.get(id)?.parentID) {
      if (id === ownChildSession) return true;
      seen.add(id);
    }
    return false;
  }

  const pin = ownChildSession
    ? setInterval(() => {
        const route = context.ui.router.current();
        if (route?.type === "session" && showsOwnSubtree(route.sessionID)) return;
        context.ui.router.navigate({ type: "session", sessionID: ownChildSession });
      }, 300)
    : undefined;

  const stop = context.data.listen(({ details: event }) => {
    const data = event?.data;
    if (!data) return;
    if (ownChildSession) trackState(event);
    if (data.sessionID) handleChildEvent(event);
  });

  return () => {
    stop();
    clearInterval(pin);
    for (const child of children.values()) clearTimeout(child.timer);
    if (ownChildSession) {
      herdr(["pane", "release-agent", ownPane, "--source", SOURCE, "--agent", "opencode", "--seq", String(++seq)])
        .catch(() => {});
    }
  };
}

export default {
  id: "viktor.herdr-subagent-panes",
  setup,
};
