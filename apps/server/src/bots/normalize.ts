// GitHub webhook -> unified bot_messages normalization (spec §2.3).
// Pure functions over the decoded JSON payload: no I/O, fully unit-testable.

import { safeGitHubUrl, sanitizeMarkdown, stripControlChars, wrapUntrustedMarkdown } from './sanitize';

export type BotMessageKind =
  | 'pr_opened' | 'pr_updated' | 'review' | 'comment'
  | 'check_failed' | 'check_passed' | 'alert' | 'status';

export interface BotAction {
  id: string;
  label: string;
  command: string;
  destructive: boolean;
}

export interface NormalizedBotMessage {
  botLogin: string;
  repoId: number;
  repoFullName: string;
  kind: BotMessageKind;
  title: string | null;
  url: string | null;
  number: number | null;
  state: string | null;
  bodyMd: string | null;
  meta: Record<string, unknown>;
  actions: BotAction[];
}

export const SUPPORTED_EVENTS = new Set([
  'pull_request', 'pull_request_review', 'pull_request_review_comment',
  'issue_comment', 'issues', 'check_run', 'check_suite', 'workflow_run',
  'dependabot_alert',
]);

export function isBotSender(payload: any): boolean {
  const sender = payload?.sender;
  if (!sender?.login) return false;
  return sender.type === 'Bot' || String(sender.login).endsWith('[bot]');
}

/**
 * Which bot authored this event? workflow/check events belong to
 * github-actions[bot] and dependabot alerts to dependabot[bot] regardless
 * of sender shape; everything else requires a bot sender.
 */
export function detectBotLogin(event: string, payload: any): string | null {
  if (event === 'check_run' || event === 'check_suite' || event === 'workflow_run') {
    return 'github-actions[bot]';
  }
  if (event === 'dependabot_alert') return 'dependabot[bot]';
  if (!isBotSender(payload)) return null;
  return String(payload.sender.login);
}

const act = (id: string, label: string, command: string, destructive = false): BotAction =>
  ({ id, label, command, destructive });

function prActions(botLogin: string, state: string | null, isIssue: boolean): BotAction[] {
  const actions: BotAction[] = [];
  if (botLogin === 'dependabot[bot]' && !isIssue) {
    actions.push(act('rebase', 'Rebase', 'rebase'));
    actions.push(act('recreate', 'Recreate', 'recreate', true));
    actions.push(act('ignore_major', 'Ignore major version', 'ignore_major', true));
    actions.push(act('ignore_minor', 'Ignore minor version', 'ignore_minor', true));
    actions.push(act('ignore_dependency', 'Ignore dependency', 'ignore_dependency', true));
    actions.push(act('show_ignore', 'Ignore conditions', 'show_ignore'));
  }
  if (botLogin === 'copilot-swe-agent[bot]' && !isIssue) {
    actions.push(act('ask_copilot', 'Ask Copilot', 'ask_copilot'));
  }
  if (!isIssue) {
    if (state === 'open') {
      actions.push(act('approve', 'Approve', 'approve'));
      actions.push(act('merge', 'Merge', 'merge', true));
      actions.push(act('squash_merge', 'Squash & Merge', 'squash_merge', true));
      actions.push(act('close', 'Close', 'close', true));
    } else if (state === 'closed') {
      actions.push(act('reopen', 'Reopen', 'reopen'));
    }
  } else {
    if (botLogin !== 'copilot-swe-agent[bot]') {
      actions.push(act('assign_copilot', 'Assign Copilot', 'assign_copilot'));
    }
    if (state === 'open') actions.push(act('close', 'Close', 'close', true));
    else if (state === 'closed') actions.push(act('reopen', 'Reopen', 'reopen'));
  }
  actions.push(act('comment', 'Comment', 'comment'));
  return actions;
}

function repoOf(payload: any): { repoId: number; repoFullName: string } | null {
  const repo = payload?.repository;
  if (!repo?.id) return null;
  return {
    repoId: Number(repo.id),
    repoFullName: String(repo.full_name ?? ''),
  };
}

function intOrNull(v: unknown): number | null {
  const n = typeof v === 'string' ? Number(v) : (v as number);
  return Number.isFinite(n) && n !== null && v !== undefined && v !== '' ? Math.trunc(n as number) : null;
}

/** Returns null when the event should be ignored (non-bot / unsupported). */
export function normalizeEvent(event: string, payload: any): NormalizedBotMessage | null {
  const result = normalizeEventInner(event, payload);
  if (!result) return null;
  // Untrusted-text boundaries: titles/states/meta strings lose control
  // chars; bodies are already sanitized and get wrapped as data markers.
  result.title = stripControlChars(result.title);
  result.state = stripControlChars(result.state);
  result.bodyMd = wrapUntrustedMarkdown(result.bodyMd);
  for (const [k, v] of Object.entries(result.meta)) {
    if (typeof v === 'string') result.meta[k] = stripControlChars(v) ?? v;
  }
  return result;
}

function normalizeEventInner(event: string, payload: any): NormalizedBotMessage | null {
  if (!SUPPORTED_EVENTS.has(event)) return null;
  const botLogin = detectBotLogin(event, payload);
  if (!botLogin) return null;
  const repo = repoOf(payload);
  if (!repo) return null;
  const base = { botLogin, repoId: repo.repoId, repoFullName: repo.repoFullName };

  switch (event) {
    case 'pull_request': {
      const pr = payload.pull_request;
      const action = String(payload.action ?? '');
      const state = pr?.merged ? 'merged' : (pr?.state ?? null);
      const kind: BotMessageKind = action === 'opened' ? 'pr_opened' : 'pr_updated';
      return {
        ...base, kind,
        title: pr?.title ?? null,
        url: safeGitHubUrl(pr?.html_url),
        number: intOrNull(pr?.number),
        state,
        bodyMd: sanitizeMarkdown(pr?.body),
        meta: {
          target_type: 'pull_request', action,
          additions: pr?.additions ?? null, deletions: pr?.deletions ?? null,
          changed_files: pr?.changed_files ?? null,
          head_sha: pr?.head?.sha ?? null,
          user: pr?.user?.login ?? null,
        },
        actions: prActions(botLogin, state, false),
      };
    }
    case 'pull_request_review': {
      const pr = payload.pull_request;
      const review = payload.review;
      return {
        ...base, kind: 'review',
        title: pr?.title ?? null,
        url: safeGitHubUrl(review?.html_url ?? pr?.html_url),
        number: intOrNull(pr?.number),
        state: review?.state ?? null,
        bodyMd: sanitizeMarkdown(review?.body),
        meta: { target_type: 'pull_request', review_state: review?.state ?? null, user: review?.user?.login ?? null },
        actions: prActions(botLogin, pr?.merged ? 'merged' : (pr?.state ?? null), false),
      };
    }
    case 'pull_request_review_comment': {
      const pr = payload.pull_request;
      const comment = payload.comment;
      return {
        ...base, kind: 'comment',
        title: pr?.title ?? null,
        url: safeGitHubUrl(comment?.html_url ?? pr?.html_url),
        number: intOrNull(pr?.number ?? comment?.pull_request_review_id),
        state: pr?.state ?? null,
        bodyMd: sanitizeMarkdown(comment?.body),
        meta: { target_type: 'pull_request', user: comment?.user?.login ?? null },
        actions: prActions(botLogin, pr?.state ?? null, false),
      };
    }
    case 'issue_comment': {
      const issue = payload.issue;
      const comment = payload.comment;
      const isPr = Boolean(issue?.pull_request);
      return {
        ...base, kind: 'comment',
        title: issue?.title ?? null,
        url: safeGitHubUrl(comment?.html_url ?? issue?.html_url),
        number: intOrNull(issue?.number),
        state: issue?.state ?? null,
        bodyMd: sanitizeMarkdown(comment?.body),
        meta: { target_type: isPr ? 'pull_request' : 'issue', user: comment?.user?.login ?? null },
        actions: prActions(botLogin, issue?.state ?? null, !isPr),
      };
    }
    case 'issues': {
      const issue = payload.issue;
      const action = String(payload.action ?? '');
      const kind: BotMessageKind = action === 'opened' ? 'pr_opened' : 'pr_updated';
      return {
        ...base, kind,
        title: issue?.title ?? null,
        url: safeGitHubUrl(issue?.html_url),
        number: intOrNull(issue?.number),
        state: issue?.state ?? null,
        bodyMd: sanitizeMarkdown(issue?.body),
        meta: { target_type: 'issue', action, user: issue?.user?.login ?? null },
        actions: prActions(botLogin, issue?.state ?? null, true),
      };
    }
    case 'dependabot_alert': {
      const alert = payload.alert;
      const pkg = alert?.dependency?.package ?? {};
      const advisory = alert?.security_advisory ?? {};
      const severity = String(alert?.security_vulnerability?.severity ?? advisory.severity ?? 'unknown').toLowerCase();
      const pkgName = String(pkg.name ?? 'unknown package');
      return {
        ...base, kind: 'alert',
        title: advisory.summary ? `${pkgName}: ${advisory.summary}` : pkgName,
        url: safeGitHubUrl(alert?.html_url ?? advisory.url),
        number: intOrNull(alert?.number),
        state: alert?.state ?? null,
        bodyMd: sanitizeMarkdown(advisory.description ?? advisory.summary),
        meta: {
          target_type: 'dependabot_alert', severity,
          package: pkgName, ecosystem: pkg.ecosystem ?? null,
          ghsa_id: advisory.ghsa_id ?? null, cve_id: advisory.cve_id ?? null,
        },
        actions: [],
      };
    }
    case 'workflow_run': {
      const run = payload.workflow_run;
      const conclusion = run?.conclusion ?? null;
      const kind: BotMessageKind =
        conclusion === 'failure' || conclusion === 'timed_out' || conclusion === 'cancelled'
          ? 'check_failed'
          : conclusion === 'success' ? 'check_passed' : 'status';
      const failed = kind === 'check_failed';
      return {
        ...base, kind,
        title: run?.name ?? 'Workflow run',
        url: safeGitHubUrl(run?.html_url),
        number: null,
        state: conclusion ?? run?.status ?? null,
        bodyMd: sanitizeMarkdown(run?.display_title),
        meta: {
          target_type: 'workflow_run', run_id: intOrNull(run?.id),
          name: run?.name ?? null, event: run?.event ?? null,
          head_branch: run?.head_branch ?? null, status: run?.status ?? null,
          conclusion, failing_jobs: failed && run?.name ? [String(run.name)] : [],
        },
        actions: failed ? [act('rerun_failed_jobs', 'Re-run Failed', 'rerun_failed_jobs')] : [],
      };
    }
    case 'check_run': {
      const check = payload.check_run;
      const conclusion = check?.conclusion ?? null;
      const kind: BotMessageKind =
        conclusion === 'failure' || conclusion === 'timed_out'
          ? 'check_failed'
          : conclusion === 'success' ? 'check_passed' : 'status';
      const failed = kind === 'check_failed';
      const pr = Array.isArray(check?.pull_requests) ? check.pull_requests[0] : undefined;
      return {
        ...base, kind,
        title: check?.name ?? 'Check run',
        url: safeGitHubUrl(check?.html_url),
        number: intOrNull(pr?.number),
        state: conclusion ?? check?.status ?? null,
        bodyMd: sanitizeMarkdown(check?.output?.summary ?? check?.output?.title),
        meta: {
          target_type: 'check_run', run_id: intOrNull(check?.id),
          name: check?.name ?? null, status: check?.status ?? null, conclusion,
          failing_jobs: failed && check?.name ? [String(check.name)] : [],
          annotations: Array.isArray(check?.output?.annotations)
            ? check.output.annotations.slice(0, 20) : [],
        },
        actions: failed ? [act('rerun_failed_jobs', 'Re-run Failed', 'rerun_failed_jobs')] : [],
      };
    }
    case 'check_suite': {
      const suite = payload.check_suite;
      const conclusion = suite?.conclusion ?? null;
      const kind: BotMessageKind =
        conclusion === 'failure' ? 'check_failed'
          : conclusion === 'success' ? 'check_passed' : 'status';
      const failed = kind === 'check_failed';
      const pr = Array.isArray(suite?.pull_requests) ? suite.pull_requests[0] : undefined;
      const headCheck = suite?.latest_check_runs?.[0];
      return {
        ...base, kind,
        title: failed && headCheck?.name ? String(headCheck.name) : 'Check suite',
        url: safeGitHubUrl(headCheck?.html_url ?? pr?.url),
        number: intOrNull(pr?.number),
        state: conclusion ?? suite?.status ?? null,
        bodyMd: null,
        meta: {
          target_type: 'check_suite', run_id: intOrNull(suite?.id),
          status: suite?.status ?? null, conclusion,
          failing_jobs: failed && headCheck?.name ? [String(headCheck.name)] : [],
        },
        actions: failed ? [act('rerun_failed_jobs', 'Re-run Failed', 'rerun_failed_jobs')] : [],
      };
    }
    default:
      return null;
  }
}
