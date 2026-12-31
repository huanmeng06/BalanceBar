#!/usr/bin/env python3
"""Evidence stays in this run; passed jobs may carry between its attempts."""
import json
import os
import subprocess
import sys
import time

NAMES = {'scope': 'CI repository checks and PR scope',
         'full': 'Full CI (CLI, probes and serial XCTest)',
         'version': 'PR-wide version-only exemption (no XCTest)',
         'smoke': 'Pre-Liquid-Glass artifact smoke',
         'reuse': 'Verified prior Full reuse (version increment; no XCTest)',
         'docs': 'PR-wide docs-only exemption (no XCTest)'}
# The Full job aggregates these split parts and is only created once they all
# finish, so a running part means Full is still in progress, not missing.
FULL_PART_PREFIXES = ('Full build-for-testing', 'Full CLI package', 'Full XCTest shard')
GATE_NAME = 'PR merge gate'
# A job no macOS runner picks up is cancelled by GitHub after 15 minutes. Allow
# that wait for the build and again for the shards, plus their own time limits.
WAIT_MINUTES = 75
WAITING = {'queued', 'in_progress', 'waiting', 'pending', 'requested'}


def event_kind(event):
    if event.get('action') != 'edited':
        return 'validation'
    changes = event.get('changes', {})
    if 'base' in changes:
        return 'retarget'
    if changes and set(changes) <= {'title', 'body'}:
        return 'metadata'
    return 'revalidate'


def pr_error(event_pr, live_pr):
    # Live draft state is authoritative: a stale Draft payload can arrive in the
    # newest run after the PR is already Ready (#549). Head/base identity below
    # still binds the credential to exactly what this run validated.
    if not live_pr or live_pr.get('state') != 'open' or live_pr.get('draft'):
        return 'Draft/closed PR has no merge credential'
    for ref, field in (('head', 'sha'), ('base', 'sha'), ('base', 'ref')):
        expected = event_pr.get(ref, {}).get(field)
        if not expected or live_pr.get(ref, {}).get(field) != expected:
            return f'PR {ref}.{field} missing/changed; fresh validation required'
    if not event_pr.get('number') or not live_pr.get('number'):
        return 'PR number identity missing; fresh validation required'
    if not live_pr.get('merge_commit_sha'):
        return 'PR merge identity unavailable; fresh validation required'
    return None


def verdict(event, event_pr, live_pr, results, version_only, lane='full'):
    if event == 'pull_request':
        error = pr_error(event_pr, live_pr)
        if error:
            return False, error
    if results['scope'] != 'success':
        return False, 'Repository/scope checks did not succeed'
    if version_only:
        return results['version'] == 'success', 'PR-wide version-only exemption; XCTest NOT executed'
    if lane == 'docs':
        return results['docs'] == 'success', 'PR-wide docs-only exemption; build and XCTest NOT executed'
    if lane == 'reuse':
        return results['reuse'] == 'success', (
            'Verified prior Ready Full reused; current HEAD XCTest NOT executed')
    return results['full'] == 'success', ('Full CI for event head/base' if event == 'pull_request'
                                        else 'Manual Full (no PR merge credential)')


def api(path, timeout=15):
    return json.loads(subprocess.check_output(['gh', 'api', path], text=True, timeout=timeout))


def job_state(job):
    return (job.get('conclusion') or job['status']) if job else 'missing'


def scope_from_history(jobs, run_id, head_sha, attempt):
    candidates = [j for j in jobs if j['name'] == NAMES['scope'] and j.get('run_attempt', attempt) < attempt]
    if not candidates:
        return None
    # Never fall back past a later failed/cancelled/skipped scope execution.
    latest = max(candidates, key=lambda j: (j['run_attempt'], j['id']))
    if (str(latest.get('run_id')) == run_id and latest.get('head_sha') == head_sha
            and latest['run_attempt'] >= 1 and latest.get('conclusion') == 'success'):
        same_execution = [j for j in candidates if str(j.get('run_id')) == run_id
                          and j.get('head_sha') == head_sha and j.get('conclusion') == 'success'
                          and j.get('started_at') == latest.get('started_at')
                          and j.get('completed_at') == latest.get('completed_at')]
        return min(same_execution, key=lambda j: (j['run_attempt'], j['id']))
    return None


def fresh_execution(job, since):
    # GitHub can clone a successful dependency into a new attempt/job ID while
    # retaining its old execution timestamps. run_attempt alone is not proof.
    if job_state(job) in WAITING:
        return True
    return bool(job.get('started_at') and job.get('completed_at')
                and job['started_at'] >= since and job['completed_at'] >= since)


def never_assigned(job):
    """GitHub cancelled the job because no hosted runner picked it up."""
    # Both fields must say so explicitly; an incomplete response is not proof.
    return bool(job and job.get('conclusion') == 'cancelled'
                and job.get('runner_name', 'unknown') in ('', None) and job.get('steps') == [])


def carried_full(job, jobs):
    """"Re-run failed jobs" copies jobs that already passed into the new attempt.

    One run always tests one merge commit, so that pass still describes the same
    code. Every split part must also be a pass here: a part that is running again
    or did not pass outranks the older aggregate.
    """
    parts = [j for j in jobs if j.get('name', '').startswith(FULL_PART_PREFIXES)]
    return (job.get('conclusion') == 'success'
            and all(any(p['name'].startswith(prefix) for p in parts)
                    for prefix in FULL_PART_PREFIXES)
            and all(p.get('conclusion') == 'success' for p in parts))


def usable_execution(key, job, jobs, since):
    if fresh_execution(job, since):
        return True
    if key == 'full':
        return carried_full(job, jobs)
    # Smoke is advisory, so any finished result may carry; it is judged below.
    return key == 'smoke' and job.get('status') == 'completed'


def verify_reuse(event_pr):
    """Re-run the evidence validator immediately before issuing the gate."""
    output = subprocess.check_output([
        'python3', '.github/scripts/ci-full-reuse.py',
        event_pr['base']['sha'], event_pr['head']['sha'], '--require'],
        text=True, timeout=30, stderr=subprocess.STDOUT)
    if 'reuse_full=true' not in output.splitlines():
        return False, 'Full reuse validator did not return a PASS'
    return True, 'Full reuse evidence revalidated at gate'


def wait_for_evidence(event, event_name):
    repo = os.environ['GITHUB_REPOSITORY']
    run_id = os.environ['GITHUB_RUN_ID']
    attempt = int(os.environ['GITHUB_RUN_ATTEMPT'])
    pr = event.get('pull_request')
    head = pr['head']['sha'] if pr else os.environ['GITHUB_SHA']
    kind = event_kind(event)
    if kind == 'metadata' and event_name == 'pull_request':
        return False, 'Metadata edit only; NO merge credential', {'event': kind}
    version_only = docs_only = False
    if pr and kind not in ('retarget', 'revalidate'):
        version_only = subprocess.check_output([
            'bash', '.github/scripts/classify-version-only-diff.sh', pr['base']['sha'], head],
            text=True, timeout=15).strip() == 'version-only'
        # Re-derive the docs exemption here; never trust the scope job's output.
        docs_only = not version_only and 'docs_only=true' in subprocess.check_output([
            'python3', '.github/scripts/ci-scope.py', pr['base']['sha'], head],
            text=True, timeout=15).splitlines()
    run_path = f'repos/{repo}/actions/runs/{run_id}'
    jobs_path = f'{run_path}/attempts/{attempt}/jobs?per_page=100'
    attempt_info = api(f'{run_path}/attempts/{attempt}', timeout=15)
    run_info = api(run_path, timeout=15)
    if (str(attempt_info.get('id')) != run_id or attempt_info.get('head_sha') != head
            or attempt_info.get('run_attempt') != attempt or not attempt_info.get('run_started_at')
            or str(run_info.get('id')) != run_id or run_info.get('head_sha') != head
            or run_info.get('run_attempt') != attempt
            or run_info.get('event') != event_name
            or run_info.get('workflow_id') is None
            or run_info.get('path') != '.github/workflows/build-and-test.yml'):
        return False, 'Attempt identity missing/mismatched', {}
    workflow_id = attempt_info.get('workflow_id') or run_info.get('workflow_id')
    if workflow_id != run_info.get('workflow_id'):
        return False, 'Workflow identity missing/mismatched', {}
    since = attempt_info['run_started_at']
    history_scope = None
    history_loaded = False
    missing_since = {}
    deadline = time.monotonic() + WAIT_MINUTES * 60

    def request(path):
        remaining = min([deadline] + [t + 60 for t in missing_since.values()]) - time.monotonic()
        if remaining <= 0:
            raise TimeoutError('Evidence deadline reached')
        return api(path, timeout=min(15, remaining))

    while True:
        expired = [key for key, start in missing_since.items() if time.monotonic() - start >= 60]
        if expired:
            return False, f'Missing fresh current-attempt evidence: {expired}; use Re-run all jobs', results
        try:
            live = request(f'repos/{repo}/pulls/{pr["number"]}') if pr else None
            if pr and (error := pr_error(pr, live)):
                return False, error, {}
            jobs = request(jobs_path)['jobs']
            own = [j for j in jobs if j.get('run_attempt') == attempt
                   and str(j.get('run_id')) == run_id and j.get('head_sha') == head]
            current = {key: next((j for j in own if j['name'] == name
                                  and usable_execution(key, j, own, since)), None)
                       for key, name in NAMES.items()}
            active = {key: any(j.get('name') == name and
                               j.get('run_attempt') == attempt and
                               str(j.get('run_id')) == run_id and
                               j.get('head_sha') == head and
                               job_state(j) != 'skipped'
                               for j in jobs) for key, name in NAMES.items()}
            if not current['scope'] and attempt > 1 and not history_loaded:
                run = request(run_path)
                if str(run['id']) != run_id or run['head_sha'] != head:
                    return False, 'Run identity mismatch; no reusable scope', {}
                history = []
                page = 1
                while True:
                    data = request(f'{run_path}/jobs?filter=all&per_page=100&page={page}')
                    history.extend(data['jobs'])
                    if len(history) >= data['total_count']:
                        break
                    if not data['jobs']:
                        return False, 'Incomplete history response; no reusable scope', {}
                    page += 1
                history_scope = scope_from_history(history, run_id, head, attempt)
                history_loaded = True
            selected = dict(current)
            selected['scope'] = current['scope'] or history_scope
            results = {key: job_state(j) for key, j in selected.items()}
            if never_assigned(selected['smoke']):
                results['smoke'] = 'no-runner'
            parts_running = any(j.get('name', '').startswith(FULL_PART_PREFIXES)
                                and j.get('run_attempt') == attempt and str(j.get('run_id')) == run_id
                                and j.get('head_sha') == head and job_state(j) in WAITING
                                for j in jobs)
            if results['full'] == 'missing' and parts_running:
                results['full'] = 'in_progress'
                active['full'] = True
            results['evidence'] = {key: {'job_id': j['id'], 'attempt': j['run_attempt']}
                                   for key, j in selected.items() if j}
            results['carried'] = [key for key in ('full', 'smoke') if selected[key]
                                  and not fresh_execution(selected[key], since)]
            results['scope_reused'] = bool(not current['scope'] and history_scope)
            results['workflow_id'] = workflow_id
            if live is not None:
                results['live_draft'] = bool(live.get('draft'))
            gate_job = next((j for j in jobs if j.get('name') == GATE_NAME
                             and str(j.get('run_id')) == run_id
                             and j.get('run_attempt') == attempt
                             and j.get('head_sha') == head), None)
            results['gate_job_id'] = gate_job.get('id') if gate_job else 'unknown'
            if version_only:
                lane = 'version'
            elif docs_only:
                lane = 'docs'
            else:
                lanes = [key for key in ('full', 'reuse') if active[key]]
                if len(lanes) > 1:
                    return False, 'Full and reuse lanes both published; fail closed', results
                lane = lanes[0] if lanes else None
            required = ['scope']
            if results['scope'] == 'success':
                if lane:
                    required.append(lane)
                else:
                    required.append('full-or-reuse')
                    results['full-or-reuse'] = 'missing' if lane is None else 'selected'
                if lane == 'full' and results['full'] == 'success':
                    required.append('smoke')
            # Missing downstream jobs get a grace period only after prerequisites succeed.
            absent = {key for key in required if results[key] == 'missing'}
            missing_since = {key: missing_since.get(key, time.monotonic()) for key in absent}
            expired = [key for key, start in missing_since.items() if time.monotonic() - start >= 60]
            if expired:
                return False, f'Missing fresh current-attempt evidence: {expired}; use Re-run all jobs', results
            if results['scope'] not in WAITING | {'missing', 'success'}:
                return False, 'Repository/scope checks did not succeed', results
            if (results['scope'] == 'success' and lane
                    and results[lane] not in WAITING | {'missing'}):
                if lane == 'reuse' and results['reuse'] == 'success':
                    try:
                        reuse_ok, reuse_reason = verify_reuse(pr)
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
                        return False, f'Full reuse revalidation failed: {exc}', results
                    results['reuse_revalidated'] = reuse_ok
                    if not reuse_ok:
                        return False, reuse_reason, results
                ok, reason = verdict(event_name, pr, live, results, version_only, lane or 'full')
                if not ok or lane in ('version', 'reuse', 'docs'):
                    return ok, reason, results
                if results['smoke'] not in WAITING | {'missing'}:
                    if results['smoke'] not in ('success', 'failure', 'no-runner'):
                        return False, 'Smoke cancelled/skipped; incomplete run (failure remains advisory)', results
                    return ok, reason, results
            if time.monotonic() >= deadline:
                return False, 'Timed out waiting for running jobs; no Full credential', results
            next_deadline = min([deadline] + [t + 60 for t in missing_since.values()])
            time.sleep(min(15, max(0, next_deadline - time.monotonic())))
        except (subprocess.CalledProcessError, json.JSONDecodeError) as exc:
            return False, f'Evidence API failed: {exc}', locals().get('results', {})
        except (subprocess.TimeoutExpired, TimeoutError) as exc:
            return False, f'Evidence request timed out: {exc}; use Re-run failed jobs', locals().get('results', {})


if __name__ == '__main__':
    event = json.load(open(os.environ['GITHUB_EVENT_PATH']))
    ok, reason, results = wait_for_evidence(event, os.environ['GITHUB_EVENT_NAME'])
    pr = event.get('pull_request') or {}
    identity = (f"Validation identity: PR #{pr.get('number', 'unknown')}; "
                f"workflow {results.get('workflow_id', 'unknown')}; "
                f"run {os.environ.get('GITHUB_RUN_ID', 'unknown')}; "
                f"attempt {os.environ.get('GITHUB_RUN_ATTEMPT', 'unknown')}; "
                f"gate {results.get('gate_job_id', 'unknown')}; "
                f"event {os.environ.get('GITHUB_EVENT_NAME', 'unknown')}/"
                f"{event.get('action', 'unknown')}; "
                f"draft {str(results.get('live_draft', pr.get('draft', False))).lower()}; "
                f"payload draft {str(pr.get('draft', False)).lower()}")
    summary = f"{'PASS' if ok else 'FAIL'}: {reason}\n{identity}\nEvent head: {pr.get('head', {}).get('sha', os.environ['GITHUB_SHA'])}\nBase: {pr.get('base', {}).get('ref')} / {pr.get('base', {}).get('sha')}\nCheckout/merge SHA: {os.environ['GITHUB_SHA']}\nResults: {results}\n"
    print(summary)
    with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as out:
        out.write(summary)
    sys.exit(0 if ok else 1)
