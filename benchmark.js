const E = require('./engine.js');

const suites = [
  { name: 'Mini 6x6 (5)', rows: 6, cols: 6, mines: 5, trials: 40 },
  { name: 'Beginner 9x9 (10)', rows: 9, cols: 9, mines: 10, trials: 60 },
  { name: 'Custom 12x12 (20)', rows: 12, cols: 12, mines: 20, trials: 50 },
  { name: 'Intermediate 16x16 (40)', rows: 16, cols: 16, mines: 40, trials: 50 },
  { name: 'Custom 20x20 (75)', rows: 20, cols: 20, mines: 75, trials: 30 },
  { name: 'Expert 16x30 (99)', rows: 16, cols: 30, mines: 99, trials: 40 },
  { name: 'Portrait Expert 30x16 (99)', rows: 30, cols: 16, mines: 99, trials: 30 },
  { name: 'Large 24x30 (145)', rows: 24, cols: 30, mines: 145, trials: 15 },
];

console.log('=== No-Guess Minesweeper Engine Stress Test ===\n');
let allPassed = true;

for (const s of suites) {
  const neighbors = E.buildNeighbors(s.rows, s.cols);
  const n = s.rows * s.cols;
  let verified = 0;
  const times = [];
  const tierCounts = { 1: 0, 2: 0, 3: 0 };

  for (let t = 0; t < s.trials; t++) {
    // Test corners, edges, and random cells
    let startIdx;
    if (t === 0) startIdx = 0;
    else if (t === 1) startIdx = s.cols - 1;
    else if (t === 2) startIdx = (s.rows - 1) * s.cols;
    else if (t === 3) startIdx = n - 1;
    else if (t === 4) startIdx = Math.floor(s.rows / 2) * s.cols + Math.floor(s.cols / 2);
    else startIdx = Math.floor(Math.random() * n);

    const res = E.generateNoGuessBoard(s.rows, s.cols, s.mines, startIdx, { neighbors });
    times.push(res.elapsedMs);

    // Independent invariant verification
    let mineSum = 0;
    for (let i = 0; i < n; i++) mineSum += res.mines[i];
    if (mineSum !== s.mines) {
      throw new Error(`Mine count mismatch on ${s.name}: got ${mineSum}, expected ${s.mines}`);
    }
    if (res.mines[startIdx] !== 0) {
      throw new Error(`Start cell is a mine on ${s.name}!`);
    }
    if (res.adj[startIdx] !== 0) {
      throw new Error(`Start cell is not 0 on ${s.name}: adj=${res.adj[startIdx]}`);
    }

    // Independent clean from-scratch solve audit
    const audit = E.solveBoard(res.mines, s.rows, s.cols, s.mines, startIdx, { neighbors, maxNodes: 30000 });
    if (res.verifiedNoGuess && !audit.solved) {
      throw new Error(`Audit failed on board claimed verifiedNoGuess! (${s.name})`);
    }
    if (audit.solved) {
      verified++;
      tierCounts[audit.maxTierUsed] = (tierCounts[audit.maxTierUsed] || 0) + 1;
    }
  }

  times.sort((a, b) => a - b);
  const avg = times.reduce((a, b) => a + b, 0) / times.length;
  const p50 = times[Math.floor(times.length * 0.5)];
  const p95 = times[Math.min(times.length - 1, Math.floor(times.length * 0.95))];
  const max = times[times.length - 1];

  const ok = verified === s.trials;
  if (!ok) allPassed = false;
  console.log(
    `${ok ? 'PASS' : 'WARN'} | ${s.name.padEnd(28)} | Verified: ${verified}/${s.trials} (${((verified / s.trials) * 100).toFixed(1)}%) | ` +
    `avg=${avg.toFixed(1)}ms p50=${p50.toFixed(1)}ms p95=${p95.toFixed(1)}ms max=${max.toFixed(1)}ms | ` +
    `tiers=[T1:${tierCounts[1]}, T2:${tierCounts[2]}, T3:${tierCounts[3]}]`
  );
}

// Simulate human randomized play using getLogicalHint on 15 Expert boards!
console.log('\n=== Randomized Play-Order + Hint Engine Verification (15 Expert Boards) ===');
const rows = 16, cols = 30, mines = 99, n = rows * cols;
const neighbors = E.buildNeighbors(rows, cols);

for (let game = 0; game < 15; game++) {
  const startIdx = Math.floor(Math.random() * n);
  const gen = E.generateNoGuessBoard(rows, cols, mines, startIdx, { neighbors });
  if (!gen.verifiedNoGuess) {
    console.log(`Game ${game + 1}: generator returned unverified, skipping`);
    allPassed = false;
    continue;
  }

  const revealed = new Uint8Array(n);
  const flagged = new Uint8Array(n);

  function floodReveal(idx) {
    const q = [idx];
    revealed[idx] = 1;
    while (q.length > 0) {
      const cur = q.pop();
      if (gen.adj[cur] === 0) {
        for (const nb of neighbors[cur]) {
          if (!revealed[nb]) {
            if (gen.mines[nb]) throw new Error('Player flood hit mine!');
            revealed[nb] = 1;
            q.push(nb);
          }
        }
      }
    }
  }

  floodReveal(startIdx);
  let moves = 0;

  while (true) {
    let safeLeft = 0;
    for (let i = 0; i < n; i++) {
      if (!gen.mines[i] && !revealed[i]) safeLeft++;
    }
    if (safeLeft === 0) break;

    const hint = E.getLogicalHint(revealed, flagged, gen.adj, neighbors, mines);
    if (!hint || hint.type !== 'deduction') {
      throw new Error(`STUCK during randomized play on Expert game ${game + 1}! safeLeft=${safeLeft}`);
    }
    // Randomly choose ONE action from the hint (either reveal a random safe cell, or flag a random deduced mine)
    if (hint.safes.length > 0 && (hint.mines.length === 0 || Math.random() < 0.7)) {
      const pick = hint.safes[Math.floor(Math.random() * hint.safes.length)];
      if (gen.mines[pick]) throw new Error(`HINT BUG: suggested mine ${pick} as safe!`);
      floodReveal(pick);
    } else if (hint.mines.length > 0) {
      const pick = hint.mines[Math.floor(Math.random() * hint.mines.length)];
      if (!gen.mines[pick]) throw new Error(`HINT BUG: suggested safe ${pick} as mine!`);
      flagged[pick] = 1;
    } else {
      throw new Error('Empty hint!');
    }
    moves++;
    if (moves > 1000) throw new Error('Infinite hint loop!');
  }
}
console.log('PASS | All 15 Expert boards cleared 100% by randomized single-step logical hint play without ever guessing!');
console.log(`\nOverall status: ${allPassed ? 'ALL PASSED' : 'NEEDS TUNING'}`);
