import { cpSync, existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const appDir = path.resolve(scriptDir, '..');
const websiteDir = path.resolve(appDir, '..');
const outputDir = path.join(appDir, 'www');

const allowedFileExtensions = new Set([
  '.html', '.js', '.css', '.txt', '.xml'
]);
const allowedDirectories = [
  'assets',
  'api',
  'data',
  'supabase'
];

if (existsSync(outputDir)) {
  rmSync(outputDir, { recursive: true, force: true });
}
mkdirSync(outputDir, { recursive: true });

for (const entry of readdirSync(websiteDir, { withFileTypes: true })) {
  if (entry.isFile() && allowedFileExtensions.has(path.extname(entry.name).toLowerCase())) {
    cpSync(path.join(websiteDir, entry.name), path.join(outputDir, entry.name));
  }
}

for (const directory of allowedDirectories) {
  const source = path.join(websiteDir, directory);
  if (existsSync(source)) {
    cpSync(source, path.join(outputDir, directory), { recursive: true });
  }
}

if (!existsSync(path.join(outputDir, 'index.html'))) {
  throw new Error('Could not find the website index.html. Mobile web assets were not generated.');
}

console.log('ShowMitra website files copied into mobile-app/www');
