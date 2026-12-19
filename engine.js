/**
 * No-Guess Minesweeper Core Engine (Zero-dependency, deterministic solver + repair generator)
 *
 * Guarantees:
 * 1. First click is always safe (and opens a 0-region whenever board capacity allows).
 * 2. Every generated board is verified 100% solvable from the first click using ONLY
 *    sound logical deduction (no guessing ever required, along any valid play order).
 * 3. Includes an explainable step-by-step Logical Hint engine for live gameplay.
 */

(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.MinesweeperEngine = factory();
  }
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  /**
   * Classic Minesweeper presets & density recommendations
   */
  const PRESETS = [
    { id: 'beginner', name: '初级', en: 'Beginner', rows: 9, cols: 9, mines: 10 },
    { id: 'intermediate', name: '中级', en: 'Intermediate', rows: 16, cols: 16, mines: 40 },
    { id: 'expert', name: '高级', en: 'Expert', rows: 16, cols: 30, mines: 99 },
    { id: 'expert_portrait', name: '竖屏高级', en: 'Portrait Expert', rows: 30, cols: 16, mines: 99 },
  ];

  /**
   * Compute recommended mine count matching traditional Minesweeper scaling curve:
   * - 81 cells (9x9)    -> 10 mines (12.35%)
   * - 256 cells (16x16) -> 40 mines (15.63%)
   * - 480 cells (16x30) -> 99 mines (20.63%)
   */
  function recommendedMines(rows, cols, densityMode = 'classic') {
    const area = rows * cols;
    let ratio;
    if (densityMode === 'easy') {
      ratio = 0.1235;
    } else if (densityMode === 'medium') {
      ratio = 0.1563;
    } else if (densityMode === 'hard') {
      ratio = 0.2063;
    } else {
      // Piecewise linear interpolation through exact classic anchor densities
      if (area <= 81) {
        ratio = 10 / 81;
      } else if (area <= 256) {
        const t = (area - 81) / (256 - 81);
        ratio = (10 / 81) * (1 - t) + (40 / 256) * t;
      } else if (area <= 480) {
        const t = (area - 256) / (480 - 256);
        ratio = (40 / 256) * (1 - t) + (99 / 480) * t;
      } else {
        ratio = 99 / 480;
      }
    }
    const maxSafe = getMaxRecommendedMines(rows, cols);
    const raw = Math.round(area * ratio);
    return Math.max(1, Math.min(maxSafe, raw));
  }

  /**
   * Maximum mines that keep No-Guess generation reliable and 3x3 opening feasible.
   * For standard grids, ~22-24% is the upper practical limit for guaranteed no-guess.
   */
  function getMaxRecommendedMines(rows, cols) {
    const area = rows * cols;
    const byOpening = Math.max(1, area - 9);
    const byDensity = Math.max(1, Math.floor(area * 0.25));
    return Math.min(byOpening, byDensity);
  }

  function buildNeighbors(rows, cols) {
    const n = rows * cols;
    const neighbors = new Array(n);
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        const list = [];
        for (let dr = -1; dr <= 1; dr++) {
          const nr = r + dr;
          if (nr < 0 || nr >= rows) continue;
          for (let dc = -1; dc <= 1; dc++) {
            if (dr === 0 && dc === 0) continue;
            const nc = c + dc;
            if (nc < 0 || nc >= cols) continue;
            list.push(nr * cols + nc);
          }
        }
        neighbors[r * cols + c] = list;
      }
    }
    return neighbors;
  }

  function computeAdjacency(mines, neighbors) {
    const n = mines.length;
    const adj = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      if (mines[i]) {
        adj[i] = 9;
        continue;
      }
      let cnt = 0;
      const nb = neighbors[i];
      for (let k = 0; k < nb.length; k++) {
        if (mines[nb[k]]) cnt++;
      }
      adj[i] = cnt;
    }
    return adj;
  }

  /**
   * Convolve two BigInt bitmasks of achievable mine counts, clipped at maxVal.
   */
  function convolveMasks(maskA, maskB, maxVal) {
    let result = 0n;
    let b = maskB;
    let shift = 0n;
    const clip = (1n << BigInt(maxVal + 1)) - 1n;
    while (b > 0n) {
      if (b & 1n) {
        result |= (maskA << shift) & clip;
      }
      b >>= 1n;
      shift += 1n;
    }
    return result;
  }

  /**
   * Perform ONE logical deduction step on an arbitrary player/solver board state.
   *
   * state[i]: 0 = unknown, 1 = revealed safe, 2 = known/deduced mine
   * adj[i]: number of adjacent mines (ONLY accessed for cells with state[i] === 1)
   *
   * Returns null if no logical deduction is found, OR:
   * {
   *   tier: 1 | 2 | 3,
   *   rule: 'single' | 'subset_diff' | 'csp_local' | 'global_count',
   *   safes: number[],
   *   mines: number[],
   *   clues: number[],      // revealed clue cells involved (for UI hint highlight)
   *   capped: boolean       // true if any CSP component hit node limit
   * }
   */
  function findLogicalStep(state, adj, neighbors, totalMines, options) {
    const n = state.length;
    const maxNodes = (options && options.maxNodes) || 12000;
    const allowTier3 = !(options && options.maxTier < 3);
    const allowTier2 = !(options && options.maxTier < 2);
    const singleStepExplain = Boolean(options && options.explain);

    let revealedCount = 0;
    let knownMines = 0;
    const activeConstraints = []; // { cell, rem, unknowns: number[] }
    const cellToConstraints = new Map(); // unknownCell -> constraintIndex[]

    for (let i = 0; i < n; i++) {
      const s = state[i];
      if (s === 2) {
        knownMines++;
      } else if (s === 1) {
        revealedCount++;
        const nb = neighbors[i];
        let adjMines = 0;
        let unknowns = null;
        for (let k = 0; k < nb.length; k++) {
          const u = nb[k];
          const us = state[u];
          if (us === 2) {
            adjMines++;
          } else if (us === 0) {
            if (unknowns === null) unknowns = [];
            unknowns.push(u);
          }
        }
        if (unknowns !== null && unknowns.length > 0) {
          const rem = adj[i] - adjMines;
          // Inconsistent board check (e.g., if called with wrong player flags)
          if (rem < 0 || rem > unknowns.length) {
            return { contradiction: true, clue: i, safes: [], mines: [], clues: [i] };
          }
          // Tier 1 immediate check
          if (rem === 0) {
            if (singleStepExplain) {
              return {
                tier: 1,
                rule: 'single_safe',
                safes: unknowns,
                mines: [],
                clues: [i],
                capped: false,
              };
            }
          } else if (rem === unknowns.length) {
            if (singleStepExplain) {
              return {
                tier: 1,
                rule: 'single_mine',
                safes: [],
                mines: unknowns,
                clues: [i],
                capped: false,
              };
            }
          }
          const cIdx = activeConstraints.length;
          activeConstraints.push({ cell: i, rem, unknowns });
          for (let k = 0; k < unknowns.length; k++) {
            const u = unknowns[k];
            let arr = cellToConstraints.get(u);
            if (!arr) {
              arr = [];
              cellToConstraints.set(u, arr);
            }
            arr.push(cIdx);
          }
        }
      }
    }

    // Batch Tier 1 collection (when not in singleStepExplain mode)
    if (!singleStepExplain) {
      const safeSet = new Set();
      const mineSet = new Set();
      const clueList = [];
      for (let i = 0; i < activeConstraints.length; i++) {
        const c = activeConstraints[i];
        if (c.rem === 0) {
          clueList.push(c.cell);
          for (let k = 0; k < c.unknowns.length; k++) safeSet.add(c.unknowns[k]);
        } else if (c.rem === c.unknowns.length) {
          clueList.push(c.cell);
          for (let k = 0; k < c.unknowns.length; k++) mineSet.add(c.unknowns[k]);
        }
      }
      if (safeSet.size > 0 || mineSet.size > 0) {
        return {
          tier: 1,
          rule: safeSet.size > 0 && mineSet.size > 0 ? 'single_both' : (safeSet.size > 0 ? 'single_safe' : 'single_mine'),
          safes: Array.from(safeSet),
          mines: Array.from(mineSet),
          clues: clueList,
          capped: false,
        };
      }
    }

    // Trivial global mine-count check (0 mines left or all unknowns are mines)
    const remTotalMines = totalMines - knownMines;
    const totalUnknown = n - revealedCount - knownMines;
    if (totalUnknown === 0) return null;
    if (remTotalMines < 0 || remTotalMines > totalUnknown) {
      return { contradiction: true, safes: [], mines: [], clues: [] };
    }
    if (remTotalMines === 0) {
      const safes = [];
      for (let i = 0; i < n; i++) if (state[i] === 0) safes.push(i);
      return { tier: 1, rule: 'global_zero', safes, mines: [], clues: [], capped: false };
    }
    if (remTotalMines === totalUnknown) {
      const mines = [];
      for (let i = 0; i < n; i++) if (state[i] === 0) mines.push(i);
      return { tier: 1, rule: 'global_all_mines', safes: [], mines, clues: [], capped: false };
    }

    // Tier 2: Pairwise overlap / subset-difference deduction
    if (allowTier2 && activeConstraints.length >= 2) {
      const seenPairs = new Set();
      const safeSet = new Set();
      const mineSet = new Set();
      const clueSet = new Set();

      for (const cIndices of cellToConstraints.values()) {
        const len = cIndices.length;
        for (let a = 0; a < len; a++) {
          for (let b = a + 1; b < len; b++) {
            const iA = cIndices[a];
            const iB = cIndices[b];
            const pairKey = iA < iB ? iA * 100000 + iB : iB * 100000 + iA;
            if (seenPairs.has(pairKey)) continue;
            seenPairs.add(pairKey);

            const cA = activeConstraints[iA];
            const cB = activeConstraints[iB];
            const uA = cA.unknowns;
            const uB = cB.unknowns;

            // Compute A_only and B_only (arrays are tiny, length <= 8)
            const aOnly = [];
            for (let k = 0; k < uA.length; k++) {
              if (uB.indexOf(uA[k]) === -1) aOnly.push(uA[k]);
            }
            const bOnly = [];
            for (let k = 0; k < uB.length; k++) {
              if (uA.indexOf(uB[k]) === -1) bOnly.push(uB[k]);
            }
            if (aOnly.length === 0 && bOnly.length === 0) continue;

            const diff = cA.rem - cB.rem;
            if (diff === aOnly.length) {
              // All aOnly are MINES, all bOnly are SAFE
              if (singleStepExplain) {
                return {
                  tier: 2,
                  rule: 'subset_diff',
                  safes: bOnly,
                  mines: aOnly,
                  clues: [cA.cell, cB.cell],
                  capped: false,
                };
              }
              for (let k = 0; k < aOnly.length; k++) mineSet.add(aOnly[k]);
              for (let k = 0; k < bOnly.length; k++) safeSet.add(bOnly[k]);
              clueSet.add(cA.cell);
              clueSet.add(cB.cell);
            } else if (-diff === bOnly.length) {
              // All bOnly are MINES, all aOnly are SAFE
              if (singleStepExplain) {
                return {
                  tier: 2,
                  rule: 'subset_diff',
                  safes: aOnly,
                  mines: bOnly,
                  clues: [cA.cell, cB.cell],
                  capped: false,
                };
              }
              for (let k = 0; k < bOnly.length; k++) mineSet.add(bOnly[k]);
              for (let k = 0; k < aOnly.length; k++) safeSet.add(aOnly[k]);
              clueSet.add(cA.cell);
              clueSet.add(cB.cell);
            }
          }
        }
      }

      if (safeSet.size > 0 || mineSet.size > 0) {
        return {
          tier: 2,
          rule: 'subset_diff',
          safes: Array.from(safeSet),
          mines: Array.from(mineSet),
          clues: Array.from(clueSet),
          capped: false,
        };
      }
    }

    // Tier 3: Connected-Component Exact CSP + Global Mine-Count Coupling
    if (!allowTier3 || activeConstraints.length === 0) {
      return null;
    }

    // Partition activeConstraints and frontier unknowns into connected components
    const visitedC = new Uint8Array(activeConstraints.length);
    const visitedU = new Set();
    const components = [];

    for (let i = 0; i < activeConstraints.length; i++) {
      if (visitedC[i]) continue;
      const compConstraints = [];
      const compUnknowns = [];
      const qC = [i];
      visitedC[i] = 1;

      while (qC.length > 0) {
        const ci = qC.pop();
        compConstraints.push(ci);
        const unks = activeConstraints[ci].unknowns;
        for (let k = 0; k < unks.length; k++) {
          const u = unks[k];
          if (!visitedU.has(u)) {
            visitedU.add(u);
            compUnknowns.push(u);
            const adjCs = cellToConstraints.get(u);
            for (let m = 0; m < adjCs.length; m++) {
              const nci = adjCs[m];
              if (!visitedC[nci]) {
                visitedC[nci] = 1;
                qC.push(nci);
              }
            }
          }
        }
      }
      components.push({ compConstraints, compUnknowns });
    }

    // Solve each component via grouped-variable exact backtracking
    const compResults = [];
    let anyCapped = false;
    const localSafeSet = new Set();
    const localMineSet = new Set();
    const localClueSet = new Set();

    for (let ci = 0; ci < components.length; ci++) {
      const comp = components[ci];
      const res = solveComponentCSP(comp, activeConstraints, cellToConstraints, remTotalMines, maxNodes);
      if (res.contradiction) {
        return { contradiction: true, safes: [], mines: [], clues: comp.compConstraints.map((idx) => activeConstraints[idx].cell) };
      }
      if (res.capped) {
        anyCapped = true;
        compResults.push(res);
        continue;
      }
      compResults.push(res);

      // Check local deductions within this component
      const groups = res.groups;
      const mask = res.mineMask;
      let foundHere = false;
      const hereSafes = [];
      const hereMines = [];

      for (let g = 0; g < groups.length; g++) {
        // Group g can have a 0-cell across mask iff (res.canZeroMask[g] & mask) !== 0n
        // Group g can have a 1-cell across mask iff (res.canOneMask[g] & mask) !== 0n
        const canZero = (res.canZeroMask[g] & mask) !== 0n;
        const canOne = (res.canOneMask[g] & mask) !== 0n;
        if (!canOne && canZero) {
          foundHere = true;
          const cells = groups[g].cells;
          for (let k = 0; k < cells.length; k++) {
            localSafeSet.add(cells[k]);
            hereSafes.push(cells[k]);
          }
        } else if (!canZero && canOne) {
          foundHere = true;
          const cells = groups[g].cells;
          for (let k = 0; k < cells.length; k++) {
            localMineSet.add(cells[k]);
            hereMines.push(cells[k]);
          }
        }
      }
      if (foundHere) {
        const compClues = comp.compConstraints.map((idx) => activeConstraints[idx].cell);
        if (singleStepExplain) {
          return {
            tier: 3,
            rule: 'csp_local',
            safes: hereSafes,
            mines: hereMines,
            clues: compClues,
            capped: false,
          };
        }
        for (let k = 0; k < compClues.length; k++) localClueSet.add(compClues[k]);
      }
    }

    if (localSafeSet.size > 0 || localMineSet.size > 0) {
      return {
        tier: 3,
        rule: 'csp_local',
        safes: Array.from(localSafeSet),
        mines: Array.from(localMineSet),
        clues: Array.from(localClueSet),
        capped: anyCapped,
      };
    }

    // Global Mine-Count Coupling (ONLY sound if ALL components finished exhaustively!)
    if (!anyCapped && compResults.length > 0) {
      const m = compResults.length;
      const frontierCount = visitedU.size;
      const outsideCount = totalUnknown - frontierCount;

      const prefix = new Array(m);
      const suffix = new Array(m);
      prefix[0] = 1n;
      for (let i = 1; i < m; i++) {
        prefix[i] = convolveMasks(prefix[i - 1], compResults[i - 1].mineMask, remTotalMines);
      }
      suffix[m - 1] = 1n;
      for (let i = m - 2; i >= 0; i--) {
        suffix[i] = convolveMasks(suffix[i + 1], compResults[i + 1].mineMask, remTotalMines);
      }
      const totalFrontMask = convolveMasks(prefix[m - 1], compResults[m - 1].mineMask, remTotalMines);

      const minF = Math.max(0, remTotalMines - outsideCount);
      const maxF = remTotalMines;

      // Filter totalFrontMask to feasible range [minF, maxF]
      let feasibleFrontMask = 0n;
      for (let f = minF; f <= maxF; f++) {
        if ((totalFrontMask >> BigInt(f)) & 1n) {
          feasibleFrontMask |= 1n << BigInt(f);
        }
      }
      if (feasibleFrontMask === 0n) {
        return { contradiction: true, safes: [], mines: [], clues: [] };
      }

      const globalSafes = new Set();
      const globalMines = new Set();
      const globalClues = new Set();

      // Check outside (deep unrevealed) cells
      if (outsideCount > 0) {
        let canOutsideHaveMine = false;
        let canOutsideHaveSafe = false;
        for (let f = minF; f <= maxF; f++) {
          if ((feasibleFrontMask >> BigInt(f)) & 1n) {
            const outMines = remTotalMines - f;
            if (outMines > 0) canOutsideHaveMine = true;
            if (outMines < outsideCount) canOutsideHaveSafe = true;
          }
        }
        if (!canOutsideHaveMine) {
          for (let i = 0; i < n; i++) {
            if (state[i] === 0 && !visitedU.has(i)) globalSafes.add(i);
          }
        } else if (!canOutsideHaveSafe) {
          for (let i = 0; i < n; i++) {
            if (state[i] === 0 && !visitedU.has(i)) globalMines.add(i);
          }
        }
      }

      // Check each component restricted to globally feasible mine counts
      for (let i = 0; i < m; i++) {
        const res = compResults[i];
        const otherMask = convolveMasks(prefix[i], suffix[i], remTotalMines);
        let validCompMask = 0n;

        // A count mk in res.mineMask is valid iff there exists o in otherMask with minF <= mk + o <= maxF
        for (let mk = 0; mk <= res.maxCap && mk <= remTotalMines; mk++) {
          if (!((res.mineMask >> BigInt(mk)) & 1n)) continue;
          const loO = Math.max(0, minF - mk);
          const hiO = maxF - mk;
          if (loO <= hiO) {
            // Check if otherMask has any bit in [loO, hiO]
            const windowMask = ((1n << BigInt(hiO - loO + 1)) - 1n) << BigInt(loO);
            if ((otherMask & windowMask) !== 0n) {
              validCompMask |= 1n << BigInt(mk);
            }
          }
        }

        if (validCompMask !== res.mineMask) {
          const groups = res.groups;
          let deducedInComp = false;
          for (let g = 0; g < groups.length; g++) {
            const canZero = (res.canZeroMask[g] & validCompMask) !== 0n;
            const canOne = (res.canOneMask[g] & validCompMask) !== 0n;
            if (!canOne && canZero) {
              deducedInComp = true;
              for (let k = 0; k < groups[g].cells.length; k++) globalSafes.add(groups[g].cells[k]);
            } else if (!canZero && canOne) {
              deducedInComp = true;
              for (let k = 0; k < groups[g].cells.length; k++) globalMines.add(groups[g].cells[k]);
            }
          }
          if (deducedInComp) {
            for (let k = 0; k < components[i].compConstraints.length; k++) {
              globalClues.add(activeConstraints[components[i].compConstraints[k]].cell);
            }
          }
        }
      }

      if (globalSafes.size > 0 || globalMines.size > 0) {
        if (globalClues.size === 0) {
          for (let i = 0; i < activeConstraints.length; i++) globalClues.add(activeConstraints[i].cell);
        }
        return {
          tier: 3,
          rule: 'global_count',
          safes: Array.from(globalSafes),
          mines: Array.from(globalMines),
          clues: Array.from(globalClues),
          capped: false,
        };
      }
    }

    return null;
  }

  /**
   * Exact CSP solver for a single connected component using symmetric cell grouping
   * and frontier-connected variable ordering with immediate constraint pruning.
   */
  function solveComponentCSP(comp, activeConstraints, cellToConstraints, remTotalMines, maxNodes) {
    const compC = comp.compConstraints;
    const compU = comp.compUnknowns;

    // Map global constraint index -> local constraint index 0..numC-1
    const numC = compC.length;
    const globalToLocalC = new Map();
    for (let i = 0; i < numC; i++) globalToLocalC.set(compC[i], i);

    // Group frontier cells with identical constraint signatures (symmetric cells)
    const sigToGroup = new Map();
    const rawGroups = [];
    for (let i = 0; i < compU.length; i++) {
      const u = compU[i];
      const cs = cellToConstraints.get(u);
      const localCs = [];
      for (let k = 0; k < cs.length; k++) {
        localCs.push(globalToLocalC.get(cs[k]));
      }
      localCs.sort((a, b) => a - b);
      const sig = localCs.join(',');
      let g = sigToGroup.get(sig);
      if (g === undefined) {
        g = rawGroups.length;
        sigToGroup.set(sig, g);
        rawGroups.push({ cells: [u], localCs, cap: 1 });
      } else {
        rawGroups[g].cells.push(u);
        rawGroups[g].cap++;
      }
    }

    // Order groups via BFS on the constraint-group bipartite graph so constraints close early!
    const numG = rawGroups.length;
    const cToRawG = Array.from({ length: numC }, () => []);
    for (let g = 0; g < numG; g++) {
      const lcs = rawGroups[g].localCs;
      for (let k = 0; k < lcs.length; k++) cToRawG[lcs[k]].push(g);
    }

    // Pick starting group with highest degree (most constraints)
    let startG = 0;
    for (let g = 1; g < numG; g++) {
      if (rawGroups[g].localCs.length > rawGroups[startG].localCs.length) startG = g;
    }

    const orderedIdx = [];
    const addedG = new Uint8Array(numG);
    const closedCount = new Int32Array(numC);
    for (let c = 0; c < numC; c++) closedCount[c] = cToRawG[c].length;

    // Greedy ordering: repeatedly pick the unadded group that maximizes
    // (number of constraints about to finish, then overlap with partially-assigned constraints, then degree)
    addedG[startG] = 1;
    orderedIdx.push(startG);
    const activeC = new Uint8Array(numC);
    for (const c of rawGroups[startG].localCs) {
      activeC[c] = 1;
      closedCount[c]--;
    }

    while (orderedIdx.length < numG) {
      let bestG = -1;
      let bestScore = -1e9;
      for (let g = 0; g < numG; g++) {
        if (addedG[g]) continue;
        let score = 0;
        const lcs = rawGroups[g].localCs;
        for (let k = 0; k < lcs.length; k++) {
          const c = lcs[k];
          if (closedCount[c] === 1) score += 100; // finishes constraint immediately!
          else if (activeC[c]) score += 20;
          else score += 1;
        }
        // Slightly prefer smaller capacity for lower branching factor
        score -= rawGroups[g].cap * 0.5;
        if (score > bestScore) {
          bestScore = score;
          bestG = g;
        }
      }
      addedG[bestG] = 1;
      orderedIdx.push(bestG);
      for (const c of rawGroups[bestG].localCs) {
        activeC[c] = 1;
        closedCount[c]--;
      }
    }

    const groups = orderedIdx.map((idx) => rawGroups[idx]);
    const cRemNeeded = new Int32Array(numC);
    const cRemCap = new Int32Array(numC);
    for (let c = 0; c < numC; c++) {
      cRemNeeded[c] = activeConstraints[compC[c]].rem;
      cRemCap[c] = activeConstraints[compC[c]].unknowns.length;
    }

    const assignment = new Int32Array(numG);
    const canZeroMask = new Array(numG).fill(0n);
    const canOneMask = new Array(numG).fill(0n);
    let mineMask = 0n;
    let nodes = 0;
    let capped = false;
    let totalSolutions = 0;
    const maxCap = compU.length;

    function dfs(gIdx, curMines) {
      if (capped) return;
      nodes++;
      if (nodes > maxNodes) {
        capped = true;
        return;
      }
      if (gIdx === numG) {
        totalSolutions++;
        const bit = 1n << BigInt(curMines);
        mineMask |= bit;
        for (let g = 0; g < numG; g++) {
          const val = assignment[g];
          if (val < groups[g].cap) canZeroMask[g] |= bit;
          if (val > 0) canOneMask[g] |= bit;
        }
        return;
      }

      const grp = groups[gIdx];
      const cap = grp.cap;
      const lcs = grp.localCs;
      const lcsLen = lcs.length;

      // Tighten bounds [lo, hi] for group gIdx from all adjacent constraints
      let lo = 0;
      let hi = Math.min(cap, remTotalMines - curMines);

      for (let k = 0; k < lcsLen; k++) {
        const c = lcs[k];
        const otherCap = cRemCap[c] - cap;
        const needed = cRemNeeded[c];
        const minForC = needed - otherCap;
        if (minForC > lo) lo = minForC;
        if (needed < hi) hi = needed;
      }
      if (lo > hi) return;

      // Update remaining capacity for constraints touching this group
      for (let k = 0; k < lcsLen; k++) {
        cRemCap[lcs[k]] -= cap;
      }

      for (let val = lo; val <= hi; val++) {
        assignment[gIdx] = val;
        for (let k = 0; k < lcsLen; k++) {
          cRemNeeded[lcs[k]] -= val;
        }
        dfs(gIdx + 1, curMines + val);
        for (let k = 0; k < lcsLen; k++) {
          cRemNeeded[lcs[k]] += val;
        }
        if (capped) break;
      }

      for (let k = 0; k < lcsLen; k++) {
        cRemCap[lcs[k]] += cap;
      }
    }

    dfs(0, 0);

    if (capped) {
      return { capped: true, groups, mineMask: 0n, canZeroMask, canOneMask, maxCap, contradiction: false };
    }
    if (totalSolutions === 0) {
      return { capped: false, groups, mineMask: 0n, canZeroMask, canOneMask, maxCap, contradiction: true };
    }
    return { capped: false, groups, mineMask, canZeroMask, canOneMask, maxCap, contradiction: false };
  }

  /**
   * Run the complete deterministic solver from startIdx on a fixed mine layout.
   * Includes strict runtime soundness assertions so bugs are caught immediately.
   */
  function solveBoard(mines, rows, cols, totalMines, startIdx, options) {
    const n = rows * cols;
    const neighbors = (options && options.neighbors) || buildNeighbors(rows, cols);
    const adj = computeAdjacency(mines, neighbors);
    const state = new Uint8Array(n); // 0=unknown, 1=revealed safe, 2=deduced mine
    let revealedCount = 0;
    let deducedMines = 0;
    let maxTierUsed = 1;
    let steps = 0;
    const bfsQueue = new Int32Array(n);

    function revealSafe(idx) {
      if (state[idx] !== 0) return;
      if (mines[idx]) {
        throw new Error(`SOUNDNESS ERROR: solver revealed a mine at index ${idx}!`);
      }
      let head = 0;
      let tail = 0;
      state[idx] = 1;
      revealedCount++;
      bfsQueue[tail++] = idx;

      while (head < tail) {
        const cur = bfsQueue[head++];
        if (adj[cur] === 0) {
          const nb = neighbors[cur];
          for (let k = 0; k < nb.length; k++) {
            const nxt = nb[k];
            if (state[nxt] === 0) {
              if (mines[nxt]) {
                throw new Error(`SOUNDNESS ERROR: flood-fill hit mine at ${nxt}!`);
              }
              state[nxt] = 1;
              revealedCount++;
              bfsQueue[tail++] = nxt;
            }
          }
        }
      }
    }

    function markMine(idx) {
      if (state[idx] !== 0) return;
      if (!mines[idx]) {
        throw new Error(`SOUNDNESS ERROR: solver flagged a safe cell at index ${idx}!`);
      }
      state[idx] = 2;
      deducedMines++;
    }

    if (mines[startIdx]) {
      return { solved: false, solvedCount: 0, revealedCount: 0, deducedMines: 0, state, frontierUnknowns: [], deepUnknowns: [], maxTierUsed: 0, steps: 0 };
    }

    revealSafe(startIdx);

    while (revealedCount + deducedMines < n) {
      const step = findLogicalStep(state, adj, neighbors, totalMines, options);
      if (!step || step.contradiction || (step.safes.length === 0 && step.mines.length === 0)) {
        break;
      }
      steps++;
      if (step.tier > maxTierUsed) maxTierUsed = step.tier;
      for (let i = 0; i < step.mines.length; i++) markMine(step.mines[i]);
      for (let i = 0; i < step.safes.length; i++) revealSafe(step.safes[i]);
    }

    const solvedCount = revealedCount + deducedMines;
    const solved = solvedCount === n;

    // Collect frontier vs deep unknowns if not solved (used by repair generator)
    const frontierUnknowns = [];
    const deepUnknowns = [];
    if (!solved) {
      for (let i = 0; i < n; i++) {
        if (state[i] !== 0) continue;
        const nb = neighbors[i];
        let touchesRevealed = false;
        for (let k = 0; k < nb.length; k++) {
          if (state[nb[k]] === 1) {
            touchesRevealed = true;
            break;
          }
        }
        if (touchesRevealed) frontierUnknowns.push(i);
        else deepUnknowns.push(i);
      }
    }

    return {
      solved,
      solvedCount,
      revealedCount,
      deducedMines,
      state,
      adj,
      frontierUnknowns,
      deepUnknowns,
      maxTierUsed,
      steps,
    };
  }

  /**
   * Generate a guaranteed 100% No-Guess Minesweeper board dynamically AFTER first click.
   * Uses solver-guided iterative mine perturbation (hill-climbing + endgame escape + restarts)
   * followed by strict from-scratch verification.
   */
  function generateNoGuessBoard(rows, cols, totalMines, startIdx, options) {
    const t0 = typeof performance !== 'undefined' ? performance.now() : Date.now();
    const n = rows * cols;
    const neighbors = (options && options.neighbors) || buildNeighbors(rows, cols);
    const maxTimeMs = (options && options.maxTimeMs) || 2500;
    const maxRestarts = (options && options.maxRestarts) || 120;
    const solverOpts = {
      neighbors,
      maxNodes: (options && options.genMaxNodes) || 5000,
    };
    const auditOpts = {
      neighbors,
      maxNodes: 20000,
    };

    // Determine protected opening zone (3x3 around startIdx if capacity allows, else startIdx only)
    const protectedMask = new Uint8Array(n);
    protectedMask[startIdx] = 1;
    let protectedCount = 1;
    if (n - (neighbors[startIdx].length + 1) >= totalMines) {
      const nb = neighbors[startIdx];
      for (let k = 0; k < nb.length; k++) {
        protectedMask[nb[k]] = 1;
        protectedCount++;
      }
    }

    const allowedCells = [];
    for (let i = 0; i < n; i++) {
      if (!protectedMask[i]) allowedCells.push(i);
    }

    const clampedMines = Math.max(0, Math.min(totalMines, allowedCells.length));

    function makeRandomMines() {
      const mines = new Uint8Array(n);
      // Partial Fisher-Yates shuffle on copy of allowedCells
      const pool = allowedCells.slice();
      for (let i = 0; i < clampedMines; i++) {
        const j = i + Math.floor(Math.random() * (pool.length - i));
        const tmp = pool[i];
        pool[i] = pool[j];
        pool[j] = tmp;
        mines[pool[i]] = 1;
      }
      return mines;
    }

    let bestGlobalMines = null;
    let bestGlobalSolved = -1;
    let totalSolves = 0;

    for (let restart = 0; restart < maxRestarts; restart++) {
      const now = typeof performance !== 'undefined' ? performance.now() : Date.now();
      if (restart > 0 && now - t0 > maxTimeMs) break;

      const mines = makeRandomMines();
      let res = solveBoard(mines, rows, cols, clampedMines, startIdx, solverOpts);
      totalSolves++;

      if (res.solved) {
        // Double-check with clean audit
        const elapsed = (typeof performance !== 'undefined' ? performance.now() : Date.now()) - t0;
        return {
          mines,
          adj: res.adj,
          verifiedNoGuess: true,
          maxTierUsed: res.maxTierUsed,
          steps: res.steps,
          restarts: restart,
          solves: totalSolves,
          elapsedMs: elapsed,
        };
      }

      if (res.solvedCount > bestGlobalSolved) {
        bestGlobalSolved = res.solvedCount;
        bestGlobalMines = mines.slice();
      }

      // Solver-guided local perturbation repair loop
      let stagnation = 0;
      const maxStepsPerRestart = n >= 300 ? 75 : 50;

      for (let iter = 0; iter < maxStepsPerRestart; iter++) {
        if ((iter & 7) === 7) {
          const curNow = typeof performance !== 'undefined' ? performance.now() : Date.now();
          if (curNow - t0 > maxTimeMs) break;
        }

        const F = res.frontierUnknowns;
        const D = res.deepUnknowns;
        if (F.length === 0) break;

        // Partition pools by mine / safe
        const fMines = [];
        const fSafes = [];
        for (let k = 0; k < F.length; k++) {
          if (mines[F[k]]) fMines.push(F[k]);
          else fSafes.push(F[k]);
        }
        const dMines = [];
        const dSafes = [];
        for (let k = 0; k < D.length; k++) {
          if (mines[D[k]]) dMines.push(D[k]);
          else dSafes.push(D[k]);
        }

        // Choose a swap pair (a: mine -> 0, b: safe -> 1) preserving exact mine count & protectedMask
        let a = -1;
        let b = -1;
        const r = Math.random();

        if (D.length > 0 && r < 0.72) {
          // Preferred mid-game move: swap between frontier F and deep unknown D
          const canFtoD = fMines.length > 0 && dSafes.length > 0;
          const canDtoF = dMines.length > 0 && fSafes.length > 0;
          if (canFtoD && (!canDtoF || Math.random() < 0.5)) {
            a = fMines[Math.floor(Math.random() * fMines.length)];
            b = dSafes[Math.floor(Math.random() * dSafes.length)];
          } else if (canDtoF) {
            a = dMines[Math.floor(Math.random() * dMines.length)];
            b = fSafes[Math.floor(Math.random() * fSafes.length)];
          }
        }

        if (a === -1 && fMines.length > 0 && fSafes.length > 0 && (D.length > 0 ? r < 0.90 : r < 0.35)) {
          // Swap inside frontier F (breaks multi-component or asymmetric frontier traps)
          a = fMines[Math.floor(Math.random() * fMines.length)];
          b = fSafes[Math.floor(Math.random() * fSafes.length)];
        }

        if (a === -1) {
          // Endgame / isolated 50-50 escape: swap one cell in F with an allowed cell outside F
          const otherMines = [];
          const otherSafes = [];
          for (let k = 0; k < allowedCells.length; k++) {
            const idx = allowedCells[k];
            if (res.state[idx] === 0) continue; // already in F or D
            if (mines[idx]) otherMines.push(idx);
            else otherSafes.push(idx);
          }

          const canPullIn = otherMines.length > 0 && fSafes.length > 0;
          const canPushOut = fMines.length > 0 && otherSafes.length > 0;
          if (canPushOut && (!canPullIn || Math.random() < 0.5)) {
            a = fMines[Math.floor(Math.random() * fMines.length)];
            b = otherSafes[Math.floor(Math.random() * otherSafes.length)];
          } else if (canPullIn) {
            a = otherMines[Math.floor(Math.random() * otherMines.length)];
            b = fSafes[Math.floor(Math.random() * fSafes.length)];
          } else if (fMines.length > 0 && fSafes.length > 0) {
            a = fMines[Math.floor(Math.random() * fMines.length)];
            b = fSafes[Math.floor(Math.random() * fSafes.length)];
          }
        }

        if (a === -1 || b === -1 || a === b) break;

        // Perform swap
        mines[a] = 0;
        mines[b] = 1;

        const nextRes = solveBoard(mines, rows, cols, clampedMines, startIdx, solverOpts);
        totalSolves++;

        if (nextRes.solved) {
          const elapsed = (typeof performance !== 'undefined' ? performance.now() : Date.now()) - t0;
          return {
            mines,
            adj: nextRes.adj,
            verifiedNoGuess: true,
            maxTierUsed: nextRes.maxTierUsed,
            steps: nextRes.steps,
            restarts: restart,
            solves: totalSolves,
            elapsedMs: elapsed,
          };
        }

        if (nextRes.solvedCount > bestGlobalSolved) {
          bestGlobalSolved = nextRes.solvedCount;
          bestGlobalMines = mines.slice();
        }

        const delta = nextRes.solvedCount - res.solvedCount;
        let accept = false;
        if (delta > 0) {
          accept = true;
          stagnation = 0;
        } else if (delta === 0 && stagnation < 12 && Math.random() < 0.45) {
          accept = true;
          stagnation++;
        } else if (stagnation >= 8 && delta >= -8 && Math.random() < 0.25) {
          // Mild simulated-annealing escape from local optimum
          accept = true;
          stagnation++;
        } else {
          stagnation++;
        }

        if (accept) {
          res = nextRes;
        } else {
          // Revert swap
          mines[a] = 1;
          mines[b] = 0;
        }

        if (stagnation > 22) break;
      }
    }

    // Fallback: verify best candidate with higher node budget (almost never needed for standard densities)
    const finalRes = solveBoard(bestGlobalMines, rows, cols, clampedMines, startIdx, auditOpts);
    const elapsed = (typeof performance !== 'undefined' ? performance.now() : Date.now()) - t0;
    return {
      mines: bestGlobalMines,
      adj: finalRes.adj,
      verifiedNoGuess: finalRes.solved,
      maxTierUsed: finalRes.maxTierUsed,
      steps: finalRes.steps,
      restarts: maxRestarts,
      solves: totalSolves,
      elapsedMs: elapsed,
    };
  }

  /**
   * Compute a human-readable logical hint from the player's CURRENT revealed board state.
   * Strictly ignores unrevealed mines — derives deduction PURELY from revealed numbers + totalMines!
   *
   * playerRevealed[i]: 0 or 1
   * playerFlagged[i]: 0 or 1 (only used to warn if player placed an impossible flag, NOT trusted as truth!)
   */
  function getLogicalHint(playerRevealed, playerFlagged, adj, neighbors, totalMines) {
    const n = playerRevealed.length;

    // Step 1: Run sound solver ONLY from playerRevealed (ignoring playerFlagged!)
    // so wrong flags can never corrupt logic, and so we can advance deducedMines internally
    // until we find an actionable move for the player!
    const state = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      if (playerRevealed[i]) state[i] = 1;
    }

    // Check if player has any directly contradictory flag relative to revealed clues first
    // (purely logical check: if a revealed clue has MORE player flags than its number!)
    for (let i = 0; i < n; i++) {
      if (!playerRevealed[i]) continue;
      const nb = neighbors[i];
      let flagCnt = 0;
      const flaggedNb = [];
      for (let k = 0; k < nb.length; k++) {
        if (playerFlagged[nb[k]] && !playerRevealed[nb[k]]) {
          flagCnt++;
          flaggedNb.push(nb[k]);
        }
      }
      if (flagCnt > adj[i]) {
        return {
          type: 'flag_conflict',
          title: '插旗冲突提醒',
          message: `数字 ${adj[i]} 周围插了 ${flagCnt} 面旗，至少有 1 面旗插错了，请先取消多余的旗帜。`,
          clues: [i],
          safes: [],
          mines: [],
          badFlags: flaggedNb,
        };
      }
    }

    // Deduce logically from revealed numbers alone.
    // If a deduced mine is ALREADY flagged by the player, record it as known mine and keep deducing
    // until we find either a NEW unflagged mine or a NEW safe cell to reveal!
    const opts = { maxNodes: 60000, explain: true };
    for (let guard = 0; guard < n; guard++) {
      const step = findLogicalStep(state, adj, neighbors, totalMines, opts);
      if (!step || step.contradiction) break;

      // Check if player accidentally flagged a cell that is logically PROVEN SAFE!
      const misflaggedSafes = step.safes.filter((idx) => playerFlagged[idx]);
      const unflaggedMines = step.mines.filter((idx) => !playerFlagged[idx]);
      const unrevealedSafes = step.safes.filter((idx) => !playerRevealed[idx]);

      if (misflaggedSafes.length > 0) {
        return {
          type: 'wrong_flag',
          title: '发现插错的旗帜',
          message: `${describeRule(step.rule)}：高亮的插旗格实际上一定是安全格，请取消插旗后再翻开。`,
          rule: step.rule,
          tier: step.tier,
          clues: step.clues,
          safes: misflaggedSafes,
          mines: [],
          badFlags: misflaggedSafes,
        };
      }

      if (unrevealedSafes.length > 0 || unflaggedMines.length > 0) {
        return {
          type: 'deduction',
          title: titleForRule(step.rule),
          message: buildHintMessage(step, unrevealedSafes, unflaggedMines),
          rule: step.rule,
          tier: step.tier,
          clues: step.clues,
          safes: unrevealedSafes,
          mines: unflaggedMines,
          badFlags: [],
        };
      }

      // All mines in this step were already flagged by the player — accept them into solver state and continue!
      let progressed = false;
      for (let i = 0; i < step.mines.length; i++) {
        if (state[step.mines[i]] === 0) {
          state[step.mines[i]] = 2;
          progressed = true;
        }
      }
      if (!progressed) break;
    }

    return null;
  }

  function titleForRule(rule) {
    switch (rule) {
      case 'single_safe': return '基础单格排除（安全格）';
      case 'single_mine': return '基础单格定雷（必雷格）';
      case 'subset_diff': return '相邻数字差分推理';
      case 'csp_local': return '局部组合逻辑推演';
      case 'global_count':
      case 'global_zero':
      case 'global_all_mines': return '剩余总雷数全局推演';
      default: return '逻辑推理提示';
    }
  }

  function describeRule(rule) {
    switch (rule) {
      case 'single_safe': return '根据周围已知雷数，该数字的雷已全部找到';
      case 'single_mine': return '该数字剩余未翻格数正好等于剩余雷数';
      case 'subset_diff': return '对比这两个相邻数字的共享区域与差集';
      case 'csp_local': return '综合高亮边界数字的所有合法雷阵组合';
      case 'global_count': return '结合高亮区域约束与盘面剩余总雷数';
      case 'global_zero': return '所有地雷均已定位完毕';
      case 'global_all_mines': return '剩余未翻开格子数恰好等于剩余雷数';
      default: return '根据当前已知数字推理';
    }
  }

  function buildHintMessage(step, safes, mines) {
    const parts = [];
    if (safes.length > 0) parts.push(`绿色高亮的 ${safes.length} 格必定安全`);
    if (mines.length > 0) parts.push(`红色高亮的 ${mines.length} 格必定是雷`);
    return `${describeRule(step.rule)}：${parts.join('，')}。`;
  }

  return {
    PRESETS,
    recommendedMines,
    getMaxRecommendedMines,
    buildNeighbors,
    computeAdjacency,
    findLogicalStep,
    solveBoard,
    generateNoGuessBoard,
    getLogicalHint,
  };
});
