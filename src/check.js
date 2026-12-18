import { spawnSync } from 'node:child_process';
const r = spawnSync('bash', ['derma-review/emu-run.sh'], { stdio: 'inherit' });
console.log('emu exit', r.status);
