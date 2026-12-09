import cf from 'cloudfront';

// CloudFront Function (viewer-request) on the distribution's DEFAULT behaviour,
// the S3 site. It decides what an extensionless path is before S3 is asked:
//
//   - a prerendered page (`/learn/couch-to-5k`) is served from its `.html` file;
//   - an app route (`/runs/<id>`) is served the SPA shell, `/200.html`;
//   - anything else is a real 404, not the shell at 200 (a soft 404).
//
// Before this, every such path fell to S3's 403 for a missing key and the
// distribution's 403 -> /200.html mapping answered it 200 with the empty shell:
// typos were soft 404s, and so was every prerendered learn guide, served the
// empty shell instead of the page the build wrote (decisions § 2896).
//
// The route table is not in this file. It lives in the KeyValueStore the web
// release writes on every deploy (`apps/web/scripts/sync_edge_routes.mjs`,
// manifest built by `apps/web/src/lib/seo/route_tree.ts`), so a new app route
// works on its first deploy rather than after the next manual Terraform apply.
// Keys: `_v` (present once a manifest has been written), `p:<path>` (the S3
// key serving that exact path), `r:<first segment>` (that segment's route
// patterns, `;`-joined: `*` one segment, `**` the rest).
//
// Fail open: before the first manifest, or if the store cannot be read, the
// request passes through unchanged and the 403 mapping serves the shell as it
// always did. A deep link must never break because the router is unsure.
//
// The www -> apex redirect runs first, as in `www_redirect.js`, which still
// serves the Lambda behaviours. A CloudFront Function has no module system to
// share it through, so `site_router.test.mjs` runs the same redirect cases
// against both files.
//
// Runtime: cloudfront-js-2.0 (async handler + KeyValueStore). Typechecked by
// `tsconfig.cloudfront.json`; behaviour pinned by `site_router.test.mjs`.

var NOT_FOUND_BODY =
	'<!doctype html><html lang="en"><head><meta charset="utf-8">' +
	'<meta name="viewport" content="width=device-width,initial-scale=1">' +
	'<meta name="robots" content="noindex">' +
	'<title>Page not found — Threkir</title>' +
	'<style>body{font-family:system-ui,sans-serif;max-width:36rem;margin:15vh auto;padding:0 1.5rem;' +
	'line-height:1.5;color:#1a1a1a;background:#fff}@media (prefers-color-scheme:dark){body{color:#eee;background:#111}a{color:#8ab4ff}}' +
	'h1{font-size:1.75rem;margin:0 0 .5rem}</style></head><body><main>' +
	'<h1>Page not found</h1><p>There is no page at this address. It may have moved, or the link may be mistyped.</p>' +
	'<p><a href="/">Threkir home</a> · <a href="/explore">Explore</a> · <a href="/learn">Learn to run</a></p>' +
	'</main></body></html>';

/**
 * @param {CloudFrontRequest} request
 * @returns {CloudFrontResponse | null}
 */
function wwwRedirect(request) {
	var headers = request.headers;
	var rawHost = headers.host && headers.host.value ? headers.host.value : '';
	var host = rawHost.toLowerCase();
	if (host.indexOf('www.') !== 0) {
		return null;
	}
	var apex = host.substring(4);
	var qs = request.querystring;
	var pairs = [];
	for (var key in qs) {
		var param = qs[key];
		if (param.multiValue) {
			for (var i = 0; i < param.multiValue.length; i++) {
				pairs.push(key + '=' + param.multiValue[i].value);
			}
		} else if (param.value !== undefined && param.value !== '') {
			pairs.push(key + '=' + param.value);
		} else {
			pairs.push(key);
		}
	}
	var query = pairs.length > 0 ? '?' + pairs.join('&') : '';
	var method = request.method ? request.method.toUpperCase() : 'GET';
	var safe = method === 'GET' || method === 'HEAD';
	return {
		statusCode: safe ? 301 : 308,
		statusDescription: safe ? 'Moved Permanently' : 'Permanent Redirect',
		headers: {
			location: { value: 'https://' + apex + request.uri + query },
		},
	};
}

/**
 * @param {string} pattern
 * @param {string[]} segs
 * @returns {boolean}
 */
function matches(pattern, segs) {
	var p = pattern.split('/');
	for (var i = 0; i < p.length; i++) {
		if (p[i] === '**') return true;
		if (i >= segs.length || segs[i] === '') return false;
		if (p[i] !== '*' && p[i] !== segs[i]) return false;
	}
	return p.length === segs.length;
}

/** @returns {CloudFrontResponse} */
function notFound() {
	return {
		statusCode: 404,
		statusDescription: 'Not Found',
		headers: {
			'content-type': { value: 'text/html; charset=utf-8' },
			'cache-control': { value: 'public, max-age=60' },
		},
		body: NOT_FOUND_BODY,
	};
}

/**
 * @param {CloudFrontEvent} event
 * @returns {Promise<CloudFrontRequest | CloudFrontResponse>}
 */
async function handler(event) {
	var request = event.request;
	var redirect = wwwRedirect(request);
	if (redirect) {
		return redirect;
	}

	var uri = request.uri;
	var path = uri.length > 1 && uri.charAt(uri.length - 1) === '/' ? uri.substring(0, uri.length - 1) : uri;
	if (path === '' || path === '/') {
		return request;
	}
	var last = path.substring(path.lastIndexOf('/') + 1);
	if (last.indexOf('.') !== -1 || path.indexOf('/_app/') === 0) {
		return request;
	}

	try {
		var kvs = cf.kvs();
		if (!(await kvs.exists('_v'))) {
			return request;
		}
		var fileKey = 'p:' + path;
		if (await kvs.exists(fileKey)) {
			request.uri = '/' + (await kvs.get(fileKey));
			return request;
		}
		var segs = path.substring(1).split('/');
		var routeKey = 'r:' + segs[0];
		if (await kvs.exists(routeKey)) {
			var patterns = (await kvs.get(routeKey)).split(';');
			for (var i = 0; i < patterns.length; i++) {
				if (matches(patterns[i], segs)) {
					request.uri = '/200.html';
					return request;
				}
			}
		}
		return notFound();
	} catch (e) {
		console.log('site_router: key value store unreadable, serving the fallback: ' + e);
		return request;
	}
}
