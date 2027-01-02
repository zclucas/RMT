// One original 6 x 6 cel sheet per draft. See Pet/Agent.md for review and publication.
'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {createHash} = require('node:crypto')
const root = path.resolve(__dirname, '..')
const pet = path.join(root, 'Pet')
const sharp = require(require.resolve('sharp', {paths: [path.join(root, 'Test/tools/PetFrames')]}))
const [command, draft, arg, title, previous] = process.argv.slice(2).filter(a => a !== '--mini')
const identifier = /^[a-zA-Z0-9_-]{1,64}$/
assert(draft && identifier.test(draft), 'PetFrames.cjs init|build|accept <draft> ...')
const source = path.join(root, 'Test/reference/PetFrames', draft)
const output = path.join(root, 'Test/output/PetFrames', draft)
const input = name => path.join(source, name)
const out = name => path.join(output, name)
const read = file => fs.readFileSync(file, 'utf8')
const save = (file, data) => fs.writeFileSync(file, JSON.stringify(data, null, 2) + '\n', 'utf8')
const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const columns = 8, fps = 24
const settings = command === 'build' ? JSON.parse(read(input('timing.json'))) : null
const size = settings?.mini ? 80 : 300
const raw = (width, height) => ({width, height, channels: 4})
const validName = (stem, name) => {
  assert(typeof stem === 'string' && identifier.test(stem) && typeof name === 'string'
    && name.trim() && !/[\r\n\t]/.test(name), 'Specify a valid action ID and display name')
}

async function init() {
  validName(arg, title)
  const catalog = JSON.parse(read(path.join(pet, 'actions.js')).match(/window\.petActions = (\[[\s\S]*?\n\]);/)[1])
  const row = catalog.find(item => item[1] === (previous || 'Touch1'))
  assert(row && row[10] === 'chibi', 'Choose a registered Q-style action as reference')
  const index = previous ? row[6] + row[7] + row[8] - 1 : 0
  const prompt = read(path.join(pet, 'Agent.md')).match(/<!-- pet-prompt -->\s*\x60{3}text\r?\n([\s\S]+?)\r?\n\x60{3}/)
  assert(prompt, 'Missing pet prompt in Pet/Agent.md')
  assert(!fs.existsSync(source) && !fs.existsSync(output), 'Use a new draft ID')
  fs.mkdirSync(source, {recursive: true})
  await sharp(path.join(pet, row[3])).extract({width: size, height: size,
    left: index % row[4] * size, top: Math.floor(index / row[4]) * size}).png().toFile(input('reference.png'))
  fs.writeFileSync(input('prompt.txt'), prompt[1] + '\n', 'utf8')
  // Starting exposure sheet from Touch1. Replace all three parts for a different action.
  const mini = process.argv.includes('--mini')
  save(input('timing.json'), {stem: arg, name: title, reference: [row[1], index],
    ...(mini ? {mini:true,scale:'fit',mirror:false} : {scale:1.285}),
    dx: 0, rise: 0, repeats: 1, oneShot: false, order: [
      [[0,2],1,[2,2],3,[4,2],5,6,[7,2],8,9,[10,2]],
      [11,[12,2],13,[14,3],[15,3],14,13,12],
      [[16,3],17,[18,2],[19,2],[20,2],[21,2],[22,2],[23,2],24,25,[26,2],[27,2],[28,3],[29,3],[30,2],31,32,33,[34,2],[35,3]]
    ]})
  console.log(source)
}

// Find the 36 bodies by connected alpha, not rigid cell crops. Keep detached
// accessories with their cell. Include the faint fringe around the ink.
function split(data, w, h) {
  const labels = new Int32Array(w*h), queue = new Int32Array(w*h), parts = []
  const alpha = i => data[i*4+3]
  for (let p = 0; p < w*h; p++) {
    if (labels[p] || alpha(p) < 38) continue
    const id = parts.length + 1
    let left = w, top = h, right = 0, bottom = 0, area = 0, sx = 0, sy = 0, tail = 1
    labels[p] = id
    queue[0] = p
    for (let head = 0; head < tail; head++) {
      const i = queue[head], x = i%w, y = Math.floor(i/w)
      if (alpha(i) >= 96) {
        area++
        sx += x
        sy += y
        left = Math.min(left, x)
        right = Math.max(right, x)
        top = Math.min(top, y)
        bottom = Math.max(bottom, y)
      }
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        const j = i + dy*w + dx
        if (j < 0 || j >= w*h || x+dx < 0 || x+dx >= w || labels[j] || alpha(j) < 38) continue
        labels[j] = id
        queue[tail++] = j
      }
    }
    parts.push({id, area, left, top, right, bottom, x: sx/area, y: sy/area})
  }
  // Two characters share a cell. Measure their minimum component area relative to the cell.
  const minBody = settings.paired ? Math.min(4400, Math.ceil(w*h/36*0.06)) : 4400
  const bodies = parts.filter(p => p.area >= minBody).sort((a,b) => b.area-a.area)
    .slice(0,36).sort((a,b) => a.y-b.y)
  assert.equal(bodies.length, 36, 'Expected 36 separate bodies. Check for joined or absent poses')
  if (settings.gridHeight !== undefined) assert(Number.isInteger(settings.gridHeight) && settings.gridHeight > 0 && settings.gridHeight <= h)
  // 分镜上下留白不均时，在五条透明行间隙指定边界，不切开任何主体。
  const cuts = settings.rowCuts
  if (cuts !== undefined) {
    assert(Array.isArray(cuts) && cuts.length === 5 && cuts.every((y,i) =>
      Number.isInteger(y) && y > (cuts[i-1] ?? 0) && y < h &&
      !parts.some(p => p.area >= 5 && p.top <= y && p.bottom >= y)), 'Check transparent row cuts')
  }
  const cell = p => (cuts ? cuts.filter(y => y < p.y).length :
    Math.min(5, Math.floor(p.y*6/(settings.gridHeight ?? h))))*6 + Math.floor(p.x*6/w)
  const ordered = []
  if (settings.paired) {
    // Detached opponents can both rank among the largest 36 components.
    // Group whole components by cell, keeping the original spacing and occlusion.
    const groups = Array.from({length:36}, () => [])
    for (const p of parts) if (p.area >= minBody) groups[cell(p)].push(p)
    groups.forEach((group, index) => {
      assert(group.length, 'Missing pair at pose ' + index)
      const left = Math.min(...group.map(p => p.left)), right = Math.max(...group.map(p => p.right))
      const top = Math.min(...group.map(p => p.top)), bottom = Math.max(...group.map(p => p.bottom))
      assert(right-left < w/6*1.1 && bottom-top < h/6*1.1, 'Joined cells at pose ' + index)
      ordered.push({left, right, top, bottom, x:(left+right)/2})
    })
  } else {
    for (let j = 0; j < 36; j += 6) ordered.push(...bodies.slice(j,j+6).sort((a,b) => a.x-b.x))
  }
  const boxes = ordered.map(body => ({...body}))
  const owner = new Int32Array(parts.length+1).fill(-1)
  for (const p of parts) {
    if (p.area < 5) continue
    const main = ordered.indexOf(p)
    const index = main < 0 ? cell(p) : main
    owner[p.id] = index
    const box = boxes[index]
    box.left = Math.min(box.left, p.left)
    box.right = Math.max(box.right, p.right)
    box.top = Math.min(box.top, p.top)
    box.bottom = Math.max(box.bottom, p.bottom)
  }
  return boxes.map(({left, top, right, bottom}, index) => {
    assert(left > 0 && top > 0 && right < w-1 && bottom < h-1, 'Source cut off at pose ' + index)
    const width = right-left+7, height = bottom-top+7, buf = Buffer.alloc(width*height*4)
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      const u = x+left-3, v = y+top-3, i = v*w+u
      if (u < 0 || u >= w || v < 0 || v >= h || !alpha(i)) continue
      let target = owner[labels[i]]
      for (let dy = -1; dy <= 1 && target < 0; dy++) for (let dx = -1; dx <= 1 && target < 0; dx++) {
        if (u+dx >= 0 && u+dx < w) target = owner[labels[i+dy*w+dx]] ?? -1
      }
      if (target === index) buf.writeUInt32LE(data.readUInt32LE(i*4), (y*width+x)*4)
    }
    return {buf, width, height, pivot: settings.paired && cuts ? width/2 : ordered[index].x-left+3,
      base: settings.paired && cuts ? height-3 : ordered[index].bottom-top+4}
  })
}

async function place(cel, i, {scale, dx, rise}) {
  const at = value => Array.isArray(value) ? value[i] : value
  const x = size/2 + at(dx), lift = at(rise)
  const width = Math.round(cel.width*scale), height = Math.round(cel.height*scale)
  const left = Math.round(x-cel.pivot*scale), top = Math.round((size===80?76:284)-lift-cel.base*scale)
  assert(Number.isFinite(scale) && scale > 0 && Number.isFinite(at(dx)) && Number.isFinite(lift)
    && Math.min(left, top, size-left-width, size-top-height) >= 0, 'Check scale, dx, rise at pose ' + i)
  const input = await sharp(cel.buf, {raw: raw(cel.width, cel.height)})
    .resize(width, height, {fit: 'fill'}).png().toBuffer()
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="300">' +
    '<ellipse cx="150" cy="284" rx="' + Math.max(0,46*(1-lift/190)) +
    '" ry="' + Math.max(0,4-lift*.021) + '" fill="#50283c" opacity="' +
    Math.max(0,.19-lift*.0024) + '"/></svg>'
  // 外设的阴影由宿主根据跳跃高度实时绘制。
  const canvas = size===80 ? sharp({create:{width:size,height:size,channels:4,background:'#00000000'}}) : sharp(Buffer.from(svg))
  const buf = await canvas.composite([{input,left,top}]).raw().toBuffer()
  let margin = size, area = 0, sx = 0, sy = 0
  for (let p = 0; p < size*size; p++) {
    if (buf[4*p+3] < 98) continue
    const x = p%size, y = Math.floor(p/size)
    margin = Math.min(margin, x, y, size-1-x, size-1-y)
    area++
    sx += x
    sy += y
  }
  assert(margin && area, 'Empty or clipped pose ' + i)
  return {buf, margin, area, x: sx/area, y: sy/area}
}

function difference(a, b, art) {
  const left = art[a], right = art[b], A = left.buf, B = right.buf
  let delta = 0
  for (let i = 0; i < A.length; i += 4) {
    const e = A[i+3], f = B[i+3]
    if (!e && !f) continue
    delta += Math.abs(e-f) + Math.min(e,f) *
      (Math.abs(A[i]-B[i]) + Math.abs(A[i+1]-B[i+1]) + Math.abs(A[i+2]-B[i+2]))/765
  }
  return {a, b, percent: +(delta*100/255/(left.area+right.area)).toFixed(1),
    px: +Math.hypot(left.x-right.x, left.y-right.y).toFixed(1)}
}

function reviewPage(file, phases, metrics) {
  const pair = ({a, b, percent, px}) => `姿势 ${a} → ${b}　${px} px　${percent}%`
  return `<!doctype html>
<html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${file} · 逐帧验收</title>
<style>
  *{box-sizing:border-box}
  body{margin:0 auto;padding:20px;max-width:1280px;font:15px/1.6 system-ui;color:#f4f0ff;background:#20212b}
  h1{font-size:22px;overflow-wrap:anywhere} h2{font-size:17px;flex-basis:100%;margin:18px 0 4px}
  header,section,main{display:flex;flex-wrap:wrap;align-items:center;gap:10px}
  header{justify-content:space-between} aside{flex:1;min-width:240px;padding:0 12px}
  button{color:inherit;background:#3a3a53;padding:6px 12px;cursor:pointer;border:1px solid #696982;border-radius:8px}
  img,canvas{display:block;max-width:100%;background:#343448;border-radius:8px}
  main button{width:calc(100% / 8 - 9px);padding:0;overflow:hidden;font-size:13px;line-height:2}
  button:hover,button[aria-pressed=true]{border-color:#ffb4cc;color:#ffb4cc}
  .light canvas{background:white} strong{color:#ffb4cc}
  @media(max-width:900px){main button{width:calc(25% - 8px)}}
  @media(max-width:520px){main button{width:calc(50% - 5px)}}
</style>
<header><h1>${file}</h1><div><button id="play">重播</button> <button id="theme">切换原帧底色</button></div></header>
<section>
  <img id="movie" src="preview.gif" width="300" alt="动作预览">
  <canvas id="detail" width="300" height="300"></canvas>
  <aside>
    <strong id="label"></strong>
    <p>${metrics.unique} 个姿势 · ${metrics.frames} 帧 · 最小余量 ${metrics.margin} px</p>
    <p>预览 ${metrics.preview} 帧 · ${metrics.seam ? '进入一次 / 循环三次 / 收尾一次' : '完整播放一次'}</p>
    <p>${metrics.seam ? '循环接缝<br>' + pair(metrics.seam) : '单次动作'}</p>
    <p>相邻变化最大<br>${pair(metrics.largest)}</p>
  </aside>
</section>
<main></main>
<script>
  const atlas = new Image(), phases = ${JSON.stringify(phases)}
  const detail = document.querySelector('#detail'), list = document.querySelector('main')
  document.querySelector('#theme').onclick = () => document.body.classList.toggle('light')
  document.querySelector('#play').onclick = () => {
    document.querySelector('#movie').src = 'preview.gif?replay=' + Date.now()
    window.scrollTo(0, 0)
  }
  atlas.onload = () => {
    let n = 0, selected
    phases.forEach((poses, part) => {
      const heading = document.createElement('h2')
      heading.textContent = ['进入','${metrics.seam ? "循环" : "本体"}','收尾'][part] + ' · ' + poses.length + ' 帧'
      list.append(heading)
      for (const pose of poses) {
        const button = document.createElement('button'), tile = document.createElement('canvas')
        tile.width = tile.height = ${size}
        tile.getContext('2d').drawImage(atlas, n%8*${size}, Math.floor(n/8)*${size}, ${size}, ${size}, 0, 0, ${size}, ${size})
        button.append(tile, '#' + (++n) + ' · 姿势 ' + pose)
        button.onclick = () => {
          selected?.setAttribute('aria-pressed','false')
          selected = button
          selected.setAttribute('aria-pressed','true')
          document.querySelector('#label').textContent = button.textContent
          detail.width = 300
          detail.getContext('2d').drawImage(tile, 0, 0, detail.width, detail.height)
          window.scrollTo(0, 0)
        }
        list.append(button)
        if (n === 1) button.click()
      }
    })
  }
  atlas.src = '${file}'
</script></html>`
}

function fingerprints(file) {
  return Object.fromEntries([input('sheet.png'), input('prompt.txt'), input('reference.png'), input('timing.json'),
    out(file), out('actions.tsv'), out('preview.gif'), out('review.html')].map(f => [path.basename(f), digest(fs.readFileSync(f))]))
}

async function build() {
  const {stem, name, order, repeats, oneShot = false} = settings
  if (settings.paired !== undefined) assert.equal(typeof settings.paired, "boolean", "paired must be true or false")
  assert.equal(typeof oneShot, "boolean")
  if (oneShot) assert.equal(repeats, 1, "Single actions must play once")
  if (settings.mirror !== undefined) assert.equal(typeof settings.mirror,'boolean','mirror must be true or false')
  validName(stem, name)
  assert(Number.isInteger(repeats) && repeats >= 1 && repeats <= 100)
  assert.equal(order.length, 3)
  const phases = order.map(keys => keys.flatMap(key => {
    const [i, count=1] = Array.isArray(key) ? key : [key]
    assert(Number.isInteger(i) && i >= 0 && i < 36 && Number.isInteger(count) && count >= 1 && count <= 256)
    return Array(count).fill(i)
  }))
  const [enter, loop, exit] = phases, frames = phases.flat()
  assert(enter.length && loop.length && exit.length && frames.length <= 256, 'Check three segment lengths')
  const {data,info} = await sharp(input('sheet.png'), {limitInputPixels: 4096*4096})
    .toColourspace('srgb').raw().toBuffer({resolveWithObject:true})
  assert.equal(info.channels, 4, 'Transparent RGBA sheet required')
  const poses = split(data, info.width, info.height)
  if (settings.mini && settings.scale === 'fit') {
    // 所有原画统一等比缩放。必要时为举起的道具和跨步让出空间。
    const at = (v,i) => Array.isArray(v) ? v[i] : v
    settings.scale = Math.min(...poses.map((p,i) => Math.min(
      (74-at(settings.rise,i))/p.base, (38+at(settings.dx,i))/p.pivot,
      (38-at(settings.dx,i))/(p.width-p.pivot), (4+at(settings.rise,i))/(p.height-p.base))))
  }
  const art = []
  for (const i of new Set(frames)) art[i] = await place(poses[i], i, settings)
  const unique = new Set(frames.map(i => digest(art[i].buf))).size
  assert(unique >= 32, 'Need at least 32 distinct poses')
  const width = columns*size, height = Math.ceil(frames.length/columns)*size
  const sheet = Buffer.alloc(width*height*4)
  frames.forEach((pose, i) => {
    const offset = (Math.floor(i/columns)*size*width + i%columns*size)*4
    for (let y = 0; y < size; y++)
      art[pose].buf.copy(sheet, offset+y*width*4, y*size*4, (y+1)*size*4)
  })
  fs.mkdirSync(output, {recursive:true})
  const file = 'RMT_' + stem + '.webp'
  const result = await sharp(sheet,{raw:raw(width,height)}).webp({lossless:true}).toFile(out(file))
  assert(result.size <= 16*1024*1024, 'WebP exceeds 16 MiB')
  const decoded = await sharp(out(file)).raw().toBuffer()
  for (let i = 0; i < sheet.length; i += 4) {
    if (sheet[i+3] !== decoded[i+3] || (sheet[i+3] && sheet.readUInt32LE(i) !== decoded.readUInt32LE(i)))
      throw Error('Lossless round trip failed at ' + i)
  }
  const row = [stem,columns,fps,enter.length,loop.length,repeats,exit.length,settings.mirror ? 1 : 0,name].join('\t')
  fs.writeFileSync(out('actions.tsv'), row+'\n', 'utf8')
  const playback = oneShot ? frames : [...enter,...loop,...loop,...loop,...exit]
  const delay = playback.map((_,i) => 10*(Math.round(100*(i+1)/fps)-Math.round(100*i/fps)))
  await sharp(Buffer.concat(playback.map(i => art[i].buf)), {raw:{...raw(size,size*playback.length),pageHeight:size}})
    .flatten({background:'#343448'}).gif({loop:1,keepDuplicateFrames:true,delay}).toFile(out('preview.gif'))
  const gif = await sharp(out('preview.gif')).metadata()
  assert(gif.pages === playback.length && gif.loop === 1, 'Check preview timing')
  const changes = frames.slice(1).map((b,i) => difference(frames[i],b,art))
  const metrics = {unique, frames:frames.length, preview:gif.pages, margin:Math.min(...art.filter(Boolean).map(a=>a.margin)),
    seam:oneShot ? null : difference(loop.at(-1),loop[0],art), largest:changes.sort((a,b) => b.percent-a.percent)[0]}
  fs.writeFileSync(out('review.html'), reviewPage(file, phases, metrics), 'utf8')
  save(out('build.json'), {file, metrics, hashes:fingerprints(file)})
  console.log(row, metrics, out('review.html'))
}

async function run() {
  assert(!fs.existsSync(out('accepted.json')), 'Already accepted. Create a new draft')
  if (command === 'init') return init()
  if (command === 'build') return build()
  assert(command === 'accept' && arg?.trim(), 'accept <draft> "review notes"')
  const report = JSON.parse(read(out('build.json')))
  assert(/^RMT_[a-zA-Z0-9_-]{1,64}\.webp$/.test(report.file))
  assert.deepEqual(fingerprints(report.file), report.hashes, 'Files changed. Rebuild and review again')
  save(out('accepted.json'), {...report, note:arg.trim(), reviewedAt:new Date().toISOString()})
  console.log(out('accepted.json'))
}
run().catch(error => { console.error(error.message); process.exitCode = 1 })
