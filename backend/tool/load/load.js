// Load test for the API: people opening the app, looking around and recording
// expenses. tool/load.sh starts a stack and runs this in k6 (https://k6.io).
//
// Visits start at a fixed rate whether or not earlier ones have finished, as
// real users do, so a slow server gets a growing queue instead of less work.
//
// Environment: BASE_URL, DURATION, RATE (visits a second).

import http from 'k6/http';
import exec from 'k6/execution';
import { check, sleep } from 'k6';

const API = `${__ENV.BASE_URL}/api/v1`;
const RATE = Number(__ENV.RATE || 5);
const DURATION = __ENV.DURATION || '60s';
const PASSWORD = 'correct horse battery';
const USERS = 6;

// Every request the visits make, and its limit: the 95th percentile in ms. One
// for each, because a single slow endpoint disappears in an overall percentile.
// See "Performance" in the README for the measurements behind them.
const READ = 250;
const WRITE = 400;
const LIMITS = {
  'POST /auth/login': 1500, // hashing the password is slow on purpose
  'POST /auth/refresh': READ,
  'GET /auth/me': READ,
  'GET /dashboard/summary': READ,
  'GET /goals': READ,
  'GET /goals/{id}': READ,
  'GET /accounts': READ,
  'GET /budget/categories': READ,
  'GET /expenses': READ,
  'GET /expenses?account_id': READ,
  'GET /income/extra': READ,
  'GET /allocations': READ,
  'GET /allocations/summary': READ,
  'GET /income/overtime/settings': READ,
  'POST /income/overtime/projections': READ,
  'POST /expenses': WRITE,
  'PATCH /expenses/{id}': WRITE,
  'DELETE /expenses/{id}': WRITE,
  'POST /allocations': WRITE,
  'DELETE /allocations/{id}': WRITE,
  'PATCH /accounts/{id}': WRITE,
};

const thresholds = {
  // Latency means nothing if the answers are errors.
  'checks{scenario:visits}': ['rate>0.99'],
  // k6 couldn't start visits on time: the server fell behind.
  dropped_iterations: ['count<1'],
};
for (const [name, limit] of Object.entries(LIMITS)) {
  thresholds[`http_req_duration{scenario:visits,name:${name}}`] = [`p(95)<${limit}`];
  // Sign-ins, say, are under 1% of the traffic: they could all fail unnoticed.
  thresholds[`checks{scenario:visits,name:${name}}`] = ['rate>0.9'];
}

export const options = {
  scenarios: {
    visits: {
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 50,
      maxVUs: 50,
    },
  },
  thresholds,
  setupTimeout: '180s',
  summaryTrendStats: ['count', 'med', 'p(95)', 'max'],
};

function send(user, name, body, id, query) {
  const [method, template] = name.split(' ');
  const path = template.split('?')[0].replace('{id}', id);
  const response = http.request(
    method,
    `${API}${path}${query ? `?${query}` : ''}`,
    body ? JSON.stringify(body) : null,
    {
      headers: {
        'Content-Type': 'application/json',
        ...(user ? { Authorization: `Bearer ${user.access}` } : {}),
      },
      tags: { name },
      timeout: '20s',
    },
  );
  const ok = check(
    response,
    {
      'answered with success': (r) =>
        r.status === 200 || r.status === { POST: 201, DELETE: 204 }[method],
    },
    { name },
  );
  if (!ok) {
    // Enough to see what's wrong, without flooding the log.
    if (exec.scenario.iterationInTest < 20) {
      console.error(`${name}: ${response.status} ${String(response.body).slice(0, 200)}`);
    }
    return null;
  }
  return response.body ? response.json() : null;
}

/** An account with about a year of modest use, seeded through the API. */
export function setup() {
  function create(user, path, body) {
    const response = http.post(`${API}${path}`, JSON.stringify(body), {
      headers: {
        'Content-Type': 'application/json',
        ...(user ? { Authorization: `Bearer ${user.access}` } : {}),
      },
      tags: { name: 'setup' },
    });
    if (response.status !== 201) {
      throw new Error(`Setup: POST ${path} answered ${response.status} ${response.body}`);
    }
    return response.json();
  }
  const times = (n, make) => Array.from({ length: n }, (_, i) => make(i));
  const day = (i) => `2026-01-${String(1 + (i % 28)).padStart(2, '0')}`;

  return times(USERS, (n) => {
    const email = `load-${n}@example.com`;
    const user = create(null, '/auth/signup', { email, password: PASSWORD });
    const ids = (path, count, body) => times(count, (i) => create(user, path, body(i)).id);

    const accounts = ids('/accounts', 5, (i) => ({ name: `Account ${i}`, balance: '5000.00' }));
    const categories = ids('/budget/categories', 10, (i) => ({
      name: `Category ${i}`,
      limit_amount: '400.00',
    }));
    const goals = ids('/goals', 6, (i) => ({
      name: `Goal ${i}`,
      target_amount: '3000.00',
      type: 'short_term',
    }));
    goals.slice(0, 3).forEach((goal) => {
      ids(`/goals/${goal}/subgoals`, 3, (i) => ({ name: `Part ${i}`, target_amount: '100.00' }));
    });
    goals.slice(3).forEach((goal, i) => {
      create(user, `/goals/${goal}/accounts`, { account_id: accounts[i] });
    });
    ids('/expenses', 100, (i) => ({
      budget_category_id: categories[i % 10],
      account_id: accounts[i % 5],
      amount: '12.50',
      description: `Expense ${i}`,
      date: day(i),
    }));
    ids('/income/extra', 12, (i) => ({
      amount: '50.00',
      date_received: day(i),
      account_id: accounts[0],
    }));
    ids('/allocations', 12, (i) => ({
      goal_id: goals[i % 6],
      account_id: accounts[4],
      amount: '10.00',
    }));
    return { email, access: user.access, refresh: user.refresh, accounts, categories, goals };
  });
}

// What people do after the overview, about as often as they would. The requests
// are the ones the app makes.
const ACTIVITIES = [
  [30, function browseTransactions(user) {
    send(user, 'GET /expenses');
    send(user, 'GET /income/extra');
  }],
  [25, function recordExpense(user) {
    const expense = send(user, 'POST /expenses', {
      budget_category_id: pick(user.categories),
      account_id: pick(user.accounts),
      amount: '8.20',
      description: 'Lunch',
      date: '2026-02-01',
    });
    if (!expense) return;
    send(user, 'GET /budget/categories');
    think();
    send(user, 'PATCH /expenses/{id}', { amount: '9.20' }, expense.id);
    // Tidied up, so that a long run doesn't get slower for having more data.
    send(user, 'DELETE /expenses/{id}', null, expense.id);
  }],
  [15, function lookAtAccount(user) {
    const id = pick(user.accounts);
    send(user, 'GET /accounts');
    send(user, 'GET /expenses?account_id', null, null, `account_id=${id}`);
    send(user, 'PATCH /accounts/{id}', { balance: '5000.00' }, id);
  }],
  [15, function allocateToGoal(user) {
    const goal = pick(user.goals);
    send(user, 'GET /goals');
    send(user, 'GET /goals/{id}', null, goal);
    const allocation = send(user, 'POST /allocations', {
      goal_id: goal,
      account_id: pick(user.accounts),
      amount: '5.00',
    });
    send(user, 'GET /allocations');
    if (allocation) send(user, 'DELETE /allocations/{id}', null, allocation.id);
  }],
  [10, function planOvertime(user) {
    send(user, 'GET /income/overtime/settings');
    send(user, 'POST /income/overtime/projections', {
      overtime_hours_per_week: '5',
      goal_id: pick(user.goals),
    });
  }],
  [5, function signInAgain(user) {
    send(null, 'POST /auth/login', { email: user.email, password: PASSWORD });
  }],
];

const pick = (list) => list[Math.floor(Math.random() * list.length)];
const think = () => sleep(0.5 + Math.random());

export default function visit(users) {
  // In turn rather than at random, so that every activity is certain to happen.
  const turn = exec.scenario.iterationInTest;
  const user = users[turn % users.length];
  if (turn % 4 === 0) send(null, 'POST /auth/refresh', { refresh: user.refresh });
  send(user, 'GET /auth/me');
  send(user, 'GET /dashboard/summary');
  send(user, 'GET /allocations/summary');
  send(user, 'GET /goals');
  send(user, 'GET /accounts');
  think();
  // 37 has no factor in common with 100, so this visits every percentage.
  let position = (turn * 37) % 100;
  for (const [share, activity] of ACTIVITIES) {
    if (position < share) return activity(user);
    position -= share;
  }
}

export function handleSummary(data) {
  const ms = (value) => `${Math.round(value)}`.padStart(7);
  const lines = [`${'95th percentile limits, in ms'.padEnd(36)} count    med    p95    max  limit`];
  const problems = [];
  for (const [name, limit] of Object.entries(LIMITS)) {
    const metric = data.metrics[`http_req_duration{scenario:visits,name:${name}}`];
    const v = metric ? metric.values : { count: 0 };
    if (!v.count) {
      problems.push(`${name} was never requested`);
      continue;
    }
    const slow = v['p(95)'] >= limit;
    if (slow) problems.push(`${name} is slow: p95 ${Math.round(v['p(95)'])} ms, limit ${limit} ms`);
    const failed = data.metrics[`checks{scenario:visits,name:${name}}`].values.fails;
    const broken = failed / v.count >= 0.1;
    if (broken) problems.push(`${name} failed ${failed} of ${v.count} times`);
    lines.push(
      `${slow || broken ? 'x' : ' '} ${name.padEnd(34)}${`${v.count}`.padStart(6)}${ms(v.med)}${ms(v['p(95)'])}${ms(v.max)}${ms(limit)}`,
    );
  }
  const checks = (data.metrics['checks{scenario:visits}'] || { values: {} }).values;
  const total = (checks.passes || 0) + (checks.fails || 0);
  const dropped = (data.metrics.dropped_iterations || { values: { count: 0 } }).values.count;
  lines.push(`Requests: ${total}, failed: ${checks.fails || 0}. Visits that couldn't start: ${dropped}.`);
  if (!total || checks.fails / total >= 0.01) {
    problems.push(`${checks.fails || 0} of ${total} requests failed (limit 1%)`);
  }
  if (dropped) problems.push(`the server fell behind: ${dropped} visits couldn't start on time`);
  return {
    stdout: `\n${lines.join('\n')}\n`,
    '/out/summary.json': JSON.stringify(data, null, 2),
    '/out/problems.txt': problems.map((p) => `${p}\n`).join(''),
    '/out/summary.txt': `${lines.join('\n')}\n`,
  };
}
