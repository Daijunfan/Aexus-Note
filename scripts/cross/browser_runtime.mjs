/**
 * Manager-only genuine per-capture Rust RPC runtime.
 * This module never launches a product window or synthesizes domain data.
 * It reads immutable reference backups, creates independent working copies,
 * and owns only the Python bridge process that it spawned itself.
 */
import * as fs from 'node:fs/promises';
import { constants } from 'node:fs';
import path from 'node:path';
import net from 'node:net';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';

const inside = (child, parent) => child === parent || child.startsWith(parent + path.sep);
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const stamp = () => new Date().toISOString();
const json = value => JSON.stringify(value, null, 2) + '\n';
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
function blocked(message) {
  const error = new Error(message);
  error.name = 'Blocked';
  return error;
}
function requireValue(condition, message) { if (!condition) throw blocked(message); }
async function fileHash(file) { return sha(await fs.readFile(file)); }

async function requireFreePort(host, port) {
  await new Promise((resolve, reject) => {
    const socket = net.createConnection({ host, port });
    socket.setTimeout(1500);
    socket.once('connect', () => {
      socket.destroy();
      reject(blocked('Bridge port is already occupied; its owner will not be terminated: ' + host + ':' + port));
    });
    socket.once('error', error => {
      socket.destroy();
      if (error.code === 'ECONNREFUSED') resolve();
      else reject(blocked('Cannot establish that bridge port is free: ' + error.message));
    });
    socket.once('timeout', () => {
      socket.destroy();
      reject(blocked('Bridge port availability check timed out; no process will be killed'));
    });
  });
}

async function immutablePath(root, relative, kind) {
  requireValue(typeof relative === 'string' && relative.length && !path.isAbsolute(relative),
    'Reference snapshot path must be relative to its manifest directory');
  const parts = relative.split(/[\\/]/);
  requireValue(parts.every(part => part && part !== '.' && part !== '..'), 'Unsafe reference snapshot path');
  let current = root;
  for (const part of parts) {
    current = path.join(current, part);
    const stat = await fs.lstat(current);
    requireValue(!stat.isSymbolicLink(), 'Reference snapshot contains a symlink: ' + current);
  }
  const resolved = await fs.realpath(current);
  requireValue(inside(resolved, root), 'Reference snapshot resolves outside its declared root');
  const stat = await fs.stat(resolved);
  requireValue(kind === 'directory' ? stat.isDirectory() : stat.isFile(), 'Invalid reference ' + kind + ': ' + resolved);
  return resolved;
}

async function copyAttachments(source, destination) {
  await fs.mkdir(destination);
  const entries = [];
  async function visit(from, to, relative) {
    const children = await fs.readdir(from, { withFileTypes: true });
    children.sort((a, b) => a.name.localeCompare(b.name));
    for (const child of children) {
      const fromChild = path.join(from, child.name), toChild = path.join(to, child.name);
      const itemPath = relative ? relative + '/' + child.name : child.name;
      requireValue(!child.isSymbolicLink(), 'Reference attachment symlink is not allowed: ' + itemPath);
      if (child.isDirectory()) {
        await fs.mkdir(toChild);
        await visit(fromChild, toChild, itemPath);
      } else {
        requireValue(child.isFile(), 'Reference attachment is not a regular file: ' + itemPath);
        const sourceHash = await fileHash(fromChild);
        await fs.copyFile(fromChild, toChild, constants.COPYFILE_EXCL);
        const stat = await fs.stat(toChild);
        const copiedHash = await fileHash(toChild);
        requireValue(stat.nlink === 1 && copiedHash === sourceHash, 'Attachment copy differs from immutable source: ' + itemPath);
        entries.push({ path: itemPath, bytes: stat.size, sha256: copiedHash });
      }
    }
  }
  await visit(source, destination, '');
  return entries;
}

export async function createManagedRuntime({ caseRoot, referenceManifestPath, sourceRoot, cli, bridgeUrl, timeout }) {
  requireValue(caseRoot && cli, 'Managed mode requires --case-root and an explicit --cli');
  const url = new URL(bridgeUrl);
  requireValue(url.protocol === 'http:' && ['127.0.0.1', 'localhost'].includes(url.hostname) &&
    Number(url.port || 80) === 14731, 'Managed bridge requires loopback port 14731, matching the actual Vite proxy');
  const requested = path.resolve(caseRoot);
  const parent = await fs.realpath(path.dirname(requested));
  const root = path.join(parent, path.basename(requested));
  const parts = root.split(path.sep);
  requireValue(/^\/(?:private\/)?tmp\//.test(root) &&
    parts.some(part => part.startsWith('aexus-cross-manager-')) &&
    parts.some(part => part.startsWith('browser-')),
  '--case-root must be a fresh /tmp/aexus-cross-manager-*/browser-* directory');
  try {
    const stat = await fs.lstat(root);
    requireValue(stat.isDirectory() && !stat.isSymbolicLink() && (await fs.readdir(root)).length === 0,
      '--case-root must be new or empty; existing case artifacts are never overwritten');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    await fs.mkdir(root);
  }
  const referenceRoot = await fs.realpath(path.dirname(path.resolve(referenceManifestPath)));
  const frozenRoot = await fs.realpath(sourceRoot);
  requireValue(!inside(root, referenceRoot) && !inside(referenceRoot, root), 'Reference and working fixture roots must be separate');
  const executable = await fs.realpath(path.resolve(cli));
  const executableStat = await fs.stat(executable);
  requireValue(executableStat.isFile(), '--cli must identify an existing real Rust executable');
  await fs.access(executable, constants.X_OK);
  const bridgeFile = path.join(frozenRoot, 'scripts/cross/rpc_bridge.py');
  const bridgeHash = await fileHash(bridgeFile);
  const description = {
    mode: 'managed_per_case_real_rust_rpc', caseRoot: root, referenceRoot, sourceRoot: frozenRoot,
    executable, executableSha256: await fileHash(executable), executableBytes: executableStat.size,
    bridgeFile, bridgeSha256: bridgeHash, bridgeUrl: url.origin,
    helperFile: fileURLToPath(import.meta.url), helperSha256: await fileHash(fileURLToPath(import.meta.url)),
    processOwnership: 'Only this helper-created bridge child receives SIGTERM; no unknown listener or app is terminated',
    cleanup: 'Working DBs, attachments, state evidence and logs remain in caseRoot for Manager review and final cleanup',
  };
  await fs.writeFile(path.join(root, 'runtime-manifest.json'), json(description), { flag: 'wx' });
  let active = null;
  let permanentlyBlocked = false;

  async function stopCase() {
    if (!active) return { state: 'NO_OWNED_CHILD' };
    const current = active;
    const result = { pid: current.child?.pid ?? null, database: current.database,
      stoppedAt: stamp(), signal: null, ownedChild: true };
    if (current.child && current.exit === undefined) {
      result.signal = 'SIGTERM';
      current.child.kill('SIGTERM');
      let timer;
      try {
        await Promise.race([
          current.exited,
          new Promise((_resolve, reject) => {
            timer = setTimeout(() => reject(blocked('Owned bridge did not exit after SIGTERM; runtime remains blocked, pid=' +
              current.child.pid)), 20000);
          }),
        ]);
      } catch (error) {
        permanentlyBlocked = true;
        result.state = 'STOP_TIMEOUT'; result.error = error.message;
        await fs.writeFile(path.join(current.directory, 'bridge-stop.json'), json(result));
        throw error;
      } finally { clearTimeout(timer); }
    }
    result.exit = current.exit ?? null;
    result.state = 'OWNED_CHILD_EXITED';
    await fs.writeFile(path.join(current.directory, 'bridge-stop.json'), json(result));
    active = null;
    return result;
  }

  async function startCase(capture, engine) {
    requireValue(!active && !permanentlyBlocked, 'An owned bridge is still active or failed cleanup; refusing another case');
    requireValue(['chromium', 'webkit'].includes(engine), 'Unsupported real browser engine');
    requireValue(/^[A-Za-z0-9_-]+\.png$/.test(capture.file), 'Unsafe capture filename for isolated case directory');
    const snapshot = capture.fixtureSnapshot;
    requireValue(snapshot && snapshot.method === 'sqlite3_backup' && snapshot.status === 'ok',
      'Capture lacks a successful independent sqlite3_backup snapshot: ' + capture.file);
    requireValue(typeof snapshot.databaseSha256 === 'string' && /^[a-fA-F0-9]{64}$/.test(snapshot.databaseSha256),
      'Capture snapshot lacks an actual database SHA256');
    requireValue(capture.uiState && typeof capture.uiState.path === 'string', 'Capture lacks its actual UI state path');
    await requireFreePort('127.0.0.1', 14731);
    requireValue(await fileHash(bridgeFile) === bridgeHash, 'Frozen bridge source changed after runtime creation');
    const sourceDatabase = await immutablePath(referenceRoot, snapshot.database, 'file');
    const sourceAttachments = await immutablePath(referenceRoot, snapshot.attachments, 'directory');
    const sourceSnapshot = await immutablePath(referenceRoot, snapshot.manifest, 'file');
    const sourceUIState = await immutablePath(referenceRoot, capture.uiState.path, 'file');
    requireValue(await fileHash(sourceDatabase) === snapshot.databaseSha256.toLowerCase(),
      'Reference database hash differs from its capture manifest');
    // sqlite3_backup targets must be self-contained; never silently omit a WAL.
    for (const suffix of ['-wal', '-journal']) {
      try {
        const stat = await fs.stat(sourceDatabase + suffix);
        requireValue(stat.size === 0, 'Reference backup has live journal content; a plain copy would be incomplete');
      } catch (error) { if (error.code !== 'ENOENT') throw error; }
    }
    const stateText = await fs.readFile(sourceUIState, 'utf8');
    const uiState = JSON.parse(stateText);
    requireValue(uiState && uiState.schemaVersion === 1 && uiState.id === capture.uiState.id,
      'Actual UI state identity does not match capture manifest');
    const engineRoot = path.join(root, engine);
    await fs.mkdir(engineRoot, { recursive: true });
    const directory = path.join(engineRoot, path.basename(capture.file, '.png'));
    await fs.mkdir(directory);
    const database = path.join(directory, 'qa.sqlite'), attachments = path.join(directory, 'attachments');
    await fs.copyFile(sourceDatabase, database, constants.COPYFILE_EXCL);
    const originalStat = await fs.stat(sourceDatabase), copiedStat = await fs.stat(database);
    requireValue(copiedStat.isFile() && copiedStat.nlink === 1 &&
      !(originalStat.dev === copiedStat.dev && originalStat.ino === copiedStat.ino),
    'Case database must be an independent regular copy');
    const copiedHash = await fileHash(database);
    requireValue(copiedHash === snapshot.databaseSha256.toLowerCase(), 'Case database copy hash mismatch');
    const attachmentFiles = await copyAttachments(sourceAttachments, attachments);
    const fixtureEvidence = {
      engine, capture: capture.file, captureId: capture.id ?? null, snapshotId: snapshot.id,
      sourceDatabase, sourceDatabaseSha256: snapshot.databaseSha256,
      sourceAttachments, sourceSnapshot, sourceSnapshotSha256: await fileHash(sourceSnapshot),
      sourceUIState, sourceUIStateSha256: sha(stateText), method: snapshot.method,
      caseDirectory: directory, database, databaseSha256BeforeLaunch: copiedHash,
      attachments, attachmentFiles, copiedAt: stamp(), referenceWasNeverOpenedByCLI: true,
      declaredReferenceSnapshot: JSON.parse(await fs.readFile(sourceSnapshot, 'utf8')),
    };
    await fs.writeFile(path.join(directory, 'fixture-evidence.json'), json(fixtureEvidence), { flag: 'wx' });
    await fs.writeFile(path.join(directory, 'reference-ui-state.json'), stateText, { flag: 'wx' });
    const stdoutFile = path.join(directory, 'bridge-stdout.log'), stderrFile = path.join(directory, 'bridge-stderr.log');
    const out = await fs.open(stdoutFile, 'wx'), err = await fs.open(stderrFile, 'wx');
    let child;
    let current;
    const childArgs = [bridgeFile, '--root', frozenRoot, '--cli', executable, '--db', database, '--port', '14731'];
    try {
      child = spawn('python3', childArgs, { cwd: frozenRoot, stdio: ['ignore', out.fd, err.fd],
        env: { ...process.env, PYTHONUNBUFFERED: '1' }, shell: false });
      current = { child, directory, database, exit: undefined };
      current.exited = new Promise(resolve => {
        child.once('error', error => { current.exit = { spawnError: error.message }; resolve(current.exit); });
        child.once('exit', (code, signal) => { current.exit = { code, signal }; resolve(current.exit); });
      });
      active = current;
    } finally { await out.close(); await err.close(); }
    const started = Date.now();
    let health = null, lastError = null;
    try {
      while (Date.now() - started < timeout) {
        if (current.exit !== undefined) throw blocked('Owned real bridge exited before healthy: ' + JSON.stringify(current.exit));
        try {
          const response = await fetch(url.origin + '/__aexus_health', { signal: AbortSignal.timeout(Math.min(1500, timeout)) });
          health = await response.json();
          if (!response.ok || health.bridge !== true || health.rustProcessAlive !== true) {
            throw new Error('Bridge has not reported a live real Rust process');
          }
          requireValue(await fs.realpath(health.databasePath) === database &&
            await fs.realpath(health.attachmentsPath) === attachments &&
            await fs.realpath(health.executablePath) === executable,
          'Observed bridge identity differs from the owned case process');
          break;
        } catch (error) { lastError = error; health = null; }
        await sleep(150);
      }
      requireValue(health, 'Owned bridge failed health verification within timeout: ' + String(lastError?.message || 'no response'));
      const processEvidence = { pid: child.pid, command: 'python3', arguments: childArgs,
        stdoutFile, stderrFile, health, startedAt: stamp() };
      await fs.writeFile(path.join(directory, 'bridge-process.json'), json(processEvidence), { flag: 'wx' });
      return { database, attachments, uiState, fixtureEvidence, health, processEvidence };
    } catch (error) {
      try { await stopCase(); } catch (cleanupError) { error.message += '; cleanup: ' + cleanupError.message; }
      throw error;
    }
  }

  return { describe: () => ({ ...description }), startCase, stopCase, close: stopCase };
}
