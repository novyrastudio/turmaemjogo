import {readFile,readdir} from 'node:fs/promises';
import assert from 'node:assert/strict';

const text=async path=>readFile(new URL(path,import.meta.url),'utf8');
const manifest=JSON.parse(await text('../public/manifest.webmanifest'));
assert.equal(manifest.name,'Turma em Jogo');
assert.equal(manifest.short_name,'Turma');
assert.equal(manifest.display,'standalone');
assert.equal(manifest.theme_color,'#2878ee');
for(const icon of manifest.icons){const buf=await readFile(new URL(`../public${icon.src}`,import.meta.url));assert.equal(buf.readUInt32BE(16),Number(icon.sizes.match(/\d+/)?.[0]));assert.equal(buf.readUInt32BE(20),Number(icon.sizes.match(/\d+/)?.[0]));}
const files=await readdir(new URL('../',import.meta.url));assert.equal(files.filter(f=>f.toLowerCase()==='index.html').length,1);
const worker=await text('../public/sw.js');assert.match(worker,/offline\.html/);assert.match(worker,/\/storage\//);assert.match(worker,/skipWaiting/);
const migration=await text('../supabase/migrations/202611290004_reading_race.sql');
for(const token of ['enable row level security','review_reading_submission','add_point_transaction','reading_images_read_scoped','file_size_limit','student_reading_progress','set_reading_vehicle'])assert.ok(migration.toLowerCase().includes(token.toLowerCase()),`missing ${token}`);
assert.match(migration,/values\('book-readings','book-readings',false/);
const rankingMigration=await text('../supabase/migrations/202611290003_product_workflows.sql');
assert.match(rankingMigration,/student_class_ranking\(\) returns table\(student_id uuid,display_name text,avatar text,balance integer,rank_position bigint\)/i);
assert.match(rankingMigration,/row_number\(\) over\(order by coalesce\(sum\(t\.amount\),0\) desc,s\.display_name\) as rank_position/i);
assert.match(rankingMigration,/r\.rank_position<=3 order by r\.rank_position/i);
assert.doesNotMatch(rankingMigration,/\bposition\b/i);
const migrations=await readdir(new URL('../supabase/migrations',import.meta.url));
for(const file of migrations.filter(name=>name.endsWith('.sql'))){
 const sql=await text(`../supabase/migrations/${file}`);
 assert.doesNotMatch(sql,/\bposition\b/i,`${file} must avoid the reserved POSITION identifier`);
}
const app=await text('../src/App.tsx');
assert.match(app,/type RankingRow=\{[^}]*rank_position:number\}/);
assert.match(app,/r\.rank_position}º/);
assert.doesNotMatch(app,/r\.position/);
assert.match(app,/auth\.getUser\(\)/,'class creation must verify the authenticated Supabase user');
assert.match(app,/from\('classes'\)\.insert\(\{\.\.\.row,teacher_id:user\.id\}\)/,'class creation must bind teacher_id to the authenticated user');
assert.match(app,/code==='42501'/,'RLS errors should get a comprehensible message');
assert.match(app,/console\.error\('\[Turma em Jogo\] Supabase request failed'/,'technical error details should remain in sanitized logs');
assert.match(app,/redactTechnicalText/,'technical logs must redact credentials');
const upload=await text('../supabase/functions/upload-reading/index.ts');
for(const token of ['file.size>5*1024*1024','matchesImage','storage.from(\'book-readings\').upload','user.is_anonymous'])assert.ok(upload.includes(token),`missing upload validation ${token}`);
console.log('PWA assets, offline shell, reading security, and authenticated class creation checks passed.');
