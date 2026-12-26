// A whole TCX with Strava's ten spaces ahead of its declaration is read in
// strava_archive_xml_members.test.ts, through the DOMParser xml_test_dom.ts
// supplies, and in a browser in tests-e2e/settings/strava-archive-import.spec.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { xmlSource } from './import';
import { repairXml } from './xml_repair';

test('an XML file starts at its declaration whatever is written ahead of it', () => {
	const xml = '<?xml version="1.0"?><a/>';
	for (const lead of ['', '          ', '\n', '\r\n\t ', '\uFEFF', '\uFEFF  ']) {
		assert.equal(xmlSource(lead + xml), xml, JSON.stringify(lead));
	}
});

test('a file with none of the three faults comes back as written', () => {
	for (const xml of [
		'<?xml version="1.0"?>\n<a xmlns:p="u"><p:b p:c="1 &amp; 2">&lt;&#38;&#x26;&quot;&apos;&gt;</p:b></a>\n',
		'<a><!-- x & <p:b> \0 --><![CDATA[x & <p:b> \0]]><?pi x & <p:b>?></a><!-- & \0 -->',
		'<a b="x:y=\'1\'" xml:lang="en"/>',
		'<a><b>cut off',
		'',
	]) {
		assert.equal(repairXml(xml), xml);
	}
});

test('a raw ampersand becomes a written one, in text and in an attribute', () => {
	assert.equal(repairXml('<a b="1 & 2">x & y &nbsp; AT&T &#; &amp;</a>'), '<a b="1 &amp; 2">x &amp; y &amp;nbsp; AT&amp;T &amp;#; &amp;</a>');
});

test('text outside the root element goes, and nothing inside it does', () => {
	assert.equal(repairXml('<a>x\0y</a>\n\0\0<!-- \0 -->\0'), '<a>x\0y</a><!-- \0 -->');
	assert.equal(repairXml('<a/> left & over > <!-- kept --> more'), '<a/><!-- kept -->');
	assert.equal(repairXml('left over\n<?xml version="1.0"?>\nand more\n<a>x</a>\n'), '<?xml version="1.0"?><a>x</a>\n');
	assert.equal(repairXml('<a><b/>\0\0'), '<a><b/>\0\0');
	assert.equal(repairXml('<a>x</a> left over <a>y</a>'), '<a>x</a><a>y</a>', 'a second document is not hidden');
	assert.equal(repairXml('no element at all'), '');
});

test('a prefix the root does not declare is declared there, once', () => {
	assert.equal(
		repairXml('<?xml version="1.0"?><g:a xmlns:q="u" x="1"><p:b s:t="1"/><p:b/><q:c/></g:a>'),
		'<?xml version="1.0"?><g:a xmlns:g="urn:undeclared:g" xmlns:p="urn:undeclared:p" xmlns:s="urn:undeclared:s" xmlns:q="u" x="1"><p:b s:t="1"/><p:b/><q:c/></g:a>',
	);
});

test('a DOCTYPE goes, and what it defines is never expanded', () => {
	const read = '<?xml version="1.0"?><a>&amp;co; &amp; x</a>';
	for (const doctype of [
		'<!DOCTYPE a>',
		'<!DOCTYPE a SYSTEM "a>b[.dtd">',
		'<!DOCTYPE a [<!ENTITY co "A & B ]>">]>',
		"<!DOCTYPE a PUBLIC 'x' 'y' [<!ENTITY % p SYSTEM 'file:///etc/passwd'> %p; <!-- it's ]> \" --><?pi ]> ' ?>] >",
	]) {
		assert.equal(repairXml(`<?xml version="1.0"?>${doctype}<a>&co; & x</a> left over`), read, doctype);
	}
});

test('a DOCTYPE that never ends, a second one or one past the root is left as written', () => {
	for (const xml of [
		'<!DOCTYPE a [<!ENTITY b "c"><a> & </a>',
		'<!DOCTYPE a "<a> & </a>',
		'<!DOCTYPE a><!DOCTYPE a><a> & </a>',
		'<a> & <!DOCTYPE a></a>',
		'<a> & </a><!DOCTYPE a>',
	]) {
		assert.equal(repairXml(xml), xml);
	}
});

test('a hostile megabyte is scanned in one pass', () => {
	const mb = 1_000_000;
	for (const unit of ['&', '<!--', '<', '<a', '<a ', '<a "', '<a "\'', '<a b="', '<a:', '<![CDATA[', '<?', '&#1', ' a', 'a', '</a>\0', '<a>', '" \'', '"', '<!DOCTYPE', '<!DOCTYPE a>', '[', ']>']) {
		for (const lead of ['', '<a>', '<a ', '<!DOCTYPE a', '<!DOCTYPE a [']) {
			const text = lead + unit.repeat(mb / unit.length);
			// CPU time, not the clock: a busy machine makes the wait longer, not the scan.
			const from = process.cpuUsage();
			repairXml(text);
			const used = process.cpuUsage(from);
			const ms = (used.user + used.system) / 1000;
			assert.ok(ms < 1000, `${JSON.stringify(lead + unit)}: ${Math.round(ms)} ms`);
		}
	}
});
