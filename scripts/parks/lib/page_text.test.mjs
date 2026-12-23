import assert from 'node:assert/strict';
import { test } from 'node:test';

import { textBlocks } from './page_text.mjs';

test('textBlocks survives broken markup and ends at the element asked for', () => {
	assert.deepEqual(textBlocks('<div id=alert>Trail <b>closed</b><div>Use 5 < 6</div></div><p>after'), ['Trail closed', 'Use 5 < 6', 'after']);
	assert.deepEqual(textBlocks('<div id=alert>Trail <b>closed</b><div>inner</div></div><p>after', { id: 'alert' }), ['Trail closed', 'inner']);
	assert.equal(textBlocks('<p>x</p>', { id: 'alert' }), null);
	assert.deepEqual(textBlocks('<p title="a > b">one</p><!-- <p>two</p> --><p>three<br>four&#8203;&amp;lt;</p><script>never closed'), ['one', 'three four&lt;']);
	assert.deepEqual(textBlocks(`<p>x</p>${'<a "'.repeat(50_000)}`), ['x']);
});

test('by default the title, menus, footer and controls are left out; `everything` keeps them and splits at a line break', () => {
	const html = '<title>Trail closures</title><nav><a>Home</a></nav><p>Closed<br>until May 1</p><button>Show</button><svg><title>icon</title></svg><footer>Office closed</footer>';
	assert.deepEqual(textBlocks(html), ['Closed until May 1']);
	assert.deepEqual(textBlocks(html, { everything: true }), ['Trail closures', 'Home', 'Closed', 'until May 1', 'Show', 'Office closed']);
});

test('a page is reduced to its text, without scripts, comments or markup', () => {
	const html = '<script>var a = "<p>no</p>"</script><!-- no --><h2>North&nbsp;Rim</h2><p>Closed <b>Nov.&#160;30</b> &ndash; May\n15 &amp;lt;</p><style>p{}';
	assert.deepEqual(textBlocks(html, { everything: true }), ['North Rim', 'Closed Nov. 30 \u2013 May 15 &lt;']);
});

test('hostile markup is reduced in linear time', () => {
	const start = Date.now();
	for (const everything of [false, true]) {
		textBlocks('<'.repeat(1_000_000), { everything });
		textBlocks('<script'.repeat(200_000), { everything });
		textBlocks('<div id='.repeat(200_000), { everything, id: 'alert' });
	}
	assert.ok(Date.now() - start < 5000);
});
