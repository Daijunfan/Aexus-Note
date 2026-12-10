import { noteText, paragraphs, segment, same } from './runtime.mjs';
import { actualNote, attachments, button, chooseAttachmentCategory, note, noteEditor, rail, slashCommand, title, upload } from './utility-helpers.mjs';

const codeText = p => (p.runs ?? []).map(r => r.text).join('');
const mono = value => paragraphs(value).filter(p => p.style === 'monostyled');
async function decorations(t, page, id) {
  const code = noteEditor(page, id).locator('.ax-editor-paragraph[data-style="monostyled"]');
  await code.first().waitFor();
  const classes = { keyword: 'let', number: '42', string: '"text"', comment: '// local' };
  const colors = {};
  for (const [name, token] of Object.entries(classes)) {
    const span = code.locator('.ax-editor-syntax-' + name).filter({ hasText: token }).first();
    await span.waitFor();
    t.assert(await span.textContent() === token, 'Syntax decoration covers a different token: ' + name);
    colors[name] = await span.evaluate(el => getComputedStyle(el).color);
  }
  const style = await code.first().evaluate(el => {
    const s = getComputedStyle(el); return [s.fontFamily, s.backgroundColor, s.borderRadius];
  });
  t.assert(new Set(Object.values(colors)).size === 4, 'Code decorations are not visually distinct');
  t.assert(/mono|Menlo|Consolas/i.test(style[0]) && !['transparent', 'rgba(0, 0, 0, 0)'].includes(style[1]) &&
    parseFloat(style[2]) > 0, 'Actual code card is missing its monospace face/background/corner styling');
  t.evidence('rendered_code_tokens', { colors, style });
}

export const U01 = {
  id: 'U01', title: 'Notes slash code, language fence, syntax tokens and durable indentation',
  async run(t) {
    const page = await t.newPage();
    const first = await actualNote(t, page, [title(t, 'slash')]);
    await slashCommand(t, page, first.editor, 'code', async () => {
      const written = await t.until(() => note(t, first.id), value => noteText(value).endsWith('\n/code'),
        'Autosave did not persist the unfinished /code trigger');
      await t.until(async () => {
        await Promise.allSettled([...t.pending]);
        return t.result.rpc.some(entry => entry.source === 'browser_UI' && entry.operation === 'note.get' &&
          entry.payload?.id === first.id && entry.updatedAt === written.updatedAt);
      }, Boolean, 'Editor did not observe the persisted command before selection');
    });
    await t.action('Type a code statement after /code', () => first.editor.pressSequentially('const answer = 42;'));
    const saved = await t.saveNote(page, first.id, v => mono(v).some(p => codeText(p) === 'const answer = 42;'), 'Slash code paragraph did not persist');
    t.assert(!noteText(saved).includes('/code'), 'Unconsumed slash command remains in code');
    const next = await actualNote(t, page, [title(t, 'rust')]);
    const line1 = 'let x = 42; // local', line2 = 'let y = "text";';
    await t.action('Type a Rust fence, two code lines and a real Tab indent', async () => {
      const { editor } = next;
      await editor.press('Enter'); await editor.pressSequentially(String.fromCharCode(96).repeat(3) + 'rust');
      await editor.press('Enter'); await editor.pressSequentially(line1); await editor.press('Enter');
      await editor.press('Tab'); await editor.pressSequentially(line2);
    });
    await t.saveNote(page, next.id, v => same(mono(v).map(codeText), [line1, '    ' + line2]), 'Real Tab did not add exactly four spaces');
    await t.action('Remove one real indentation level with Shift+Tab', () => next.editor.press('Shift+Tab'));
    const persisted = await t.saveNote(page, next.id, v => same(mono(v).map(codeText), [line1, line2]), 'Shift+Tab did not reverse the code indentation');
    t.assert(mono(persisted).every(p => p.codeLanguage === 'rust'), 'Language fence or Enter lost the code language');
    await decorations(t, page, next.id);
    const fresh = await t.reloadNote(next.id, line1); await decorations(t, fresh, next.id);
    const freshSlash = await t.reloadNote(first.id, 'const answer = 42;');
    await noteEditor(freshSlash, first.id).locator('[data-style="monostyled"]').first().waitFor();
  },
};

// Generated PCM silence; it is uploaded as an ordinary attachment. No microphone,
// audio playback, system speech service or permission surface is invoked.
function silence() {
  const bytes = Buffer.alloc(44 + 1600);
  bytes.write('RIFF', 0); bytes.writeUInt32LE(bytes.length - 8, 4); bytes.write('WAVEfmt ', 8);
  bytes.writeUInt32LE(16, 16); bytes.writeUInt16LE(1, 20); bytes.writeUInt16LE(1, 22);
  bytes.writeUInt32LE(8000, 24); bytes.writeUInt32LE(16000, 28); bytes.writeUInt16LE(2, 32);
  bytes.writeUInt16LE(16, 34); bytes.write('data', 36); bytes.writeUInt32LE(1600, 40);
  return bytes;
}
export const U02 = {
  id: 'U02', title: 'Audio draft barrier/cancel and silent WAV attachment integrity (no capture or playback)',
  async run(t) {
    t.result.scope = 'Draft UI, navigation guard and cancellation only; generated silent PCM bytes as an attachment. Device capture, playback and speech recognition are untested.';
    const page = await t.newPage(); const owner = await actualNote(t, page, [title(t, 'audio-owner')]);
    const before = await attachments(t);
    await slashCommand(t, page, owner.editor, 'audio');
    const draft = page.locator('.ax-editor-recording-draft');
    await draft.waitFor();
    t.assert(await button(draft, '开始语音录制').isEnabled(), 'Fresh audio draft has no enabled record control');
    await draft.getByRole('textbox', { name: '语音转写' }).fill(title(t, 'draft-only'));
    await t.action('Attempt to leave a pending audio draft using the actual Map rail button',
      () => button(page.locator('.ax-activity-rail'), /^Map/).click());
    await page.locator('.ax-toast-error').filter({ hasText: /请先完成或取消新录音/ }).waitFor();
    t.assert(await t.selected(page) === owner.id && await draft.isVisible(), 'Navigation abandoned unfinished recording draft');
    await t.capture(page, 'draft-guard');
    await t.action('Cancel before accessing any microphone', () => button(draft, '取消录音').click());
    await draft.waitFor({ state: 'hidden' }); await t.flush(page);
    const cancelled = await note(t, owner.id);
    t.assert(!segment(cancelled, 'audio') && !(JSON.stringify(cancelled.document).includes('draft-only')) &&
      noteText(cancelled).trim() === title(t, 'audio-owner'), 'Cancelled draft altered note content');
    t.assert(same((await attachments(t)).map(v => v.id).sort(), before.map(v => v.id).sort()), 'Cancel left an orphan attachment');
    const [file] = await upload(t, page, owner.id, [{ name: 'silence.wav', mimeType: 'audio/wav', buffer: silence() }]);
    t.assert(file.kind === 'audio' && file.mimeType.startsWith('audio/'), 'WAV attachment lacks audio metadata');
    const fresh = await t.reloadNote(owner.id, title(t, 'audio-owner'));
    t.assert(!(await fresh.locator('.ax-editor-recording-draft').count()), 'Cancelled audio draft resurfaced');
    await rail(t, fresh, '附件中心', 'attachments');
    await chooseAttachmentCategory(t, fresh, 'audio', file.id);
    const card = fresh.locator('.ax-attachment-workspace .ax-attachment-tile').filter({
      has: fresh.locator('.ax-file-info').getByText(file.filename, { exact: true }),
    });
    await card.locator('.ax-attachment-preview .ax-file-art[data-kind="audio"]').waitFor();
    t.assert(await fresh.locator('audio').evaluateAll(nodes => nodes.every(node => node.paused && !node.autoplay)),
      'An audio element was playing or marked autoplay');
  },
};
