import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';

const styles = fs.readFileSync(new URL('../../src/styles.html', import.meta.url), 'utf8');
const index = fs.readFileSync(new URL('../../src/index.html', import.meta.url), 'utf8');

test('usa la paleta lima, negro y blanco', () => {
  assert.match(styles, /--yellow:#DCFF27/);
  assert.match(styles, /--amber:#A8C600/);
  assert.match(styles, /--navy:#000000/);
  assert.match(styles, /--cream:#F5FFD0/);
  assert.match(index, /data-theme="savings-yellow"/);
  assert.match(styles, /\.hero-section\{background:linear-gradient\(125deg,#F5FFD0 0%,var\(--yellow\) 56%,#C9EB22 100%\)\}/);
});

test('protege los colores oficiales del wordmark', () => {
  assert.match(styles, /--logo-navy:#0A264E/);
  assert.match(styles, /:root\{--logo-coral:#F2A000\}/);
  assert.match(styles, /\.brand-name\{color:var\(--logo-navy\)\}/);
  assert.match(styles, /\.brand-name strong\{color:var\(--logo-coral\)\}/);
});
