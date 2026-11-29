'use strict';
/*
 * Lambda@Edge (viewer-request) sign-in gate for the OD Form Generator.
 *
 * Every request to CloudFront passes through here. A request with a valid Cognito ID token
 * in the `od_id` cookie goes on to S3; anything else is sent to the Cognito sign-in page.
 *
 *   /_auth/callback    Cognito sends the user back here with ?code=…; we swap it for tokens
 *   /_auth/logout      clears the cookie and signs out of Cognito
 *   /_auth/signed-out  small "you are signed out" page
 *
 * Lambda@Edge cannot use environment variables, so settings.json (written by Terraform) names
 * an SSM parameter that holds the Cognito details. It is read once per container.
 */
const crypto = require('crypto');
const { SSMClient, GetParameterCommand } = require('@aws-sdk/client-ssm');
const SETTINGS = require('./settings.json'); // { parameterName, parameterRegion }

const ID_COOKIE = 'od_id';
const STATE_COOKIE = 'od_state';

let configPromise = null;
let jwksPromise = null;

function getConfig() {
  if (!configPromise) {
    const ssm = new SSMClient({ region: SETTINGS.parameterRegion });
    configPromise = ssm
      .send(new GetParameterCommand({ Name: SETTINGS.parameterName, WithDecryption: true }))
      .then(r => JSON.parse(r.Parameter.Value)) // { region, userPoolId, clientId, clientSecret, domain }
      .catch(err => { configPromise = null; throw err; });
  }
  return configPromise;
}

function issuer(cfg) {
  return `https://cognito-idp.${cfg.region}.amazonaws.com/${cfg.userPoolId}`;
}

function getKeys(cfg) {
  if (!jwksPromise) {
    jwksPromise = fetch(`${issuer(cfg)}/.well-known/jwks.json`)
      .then(r => { if (!r.ok) throw new Error('JWKS ' + r.status); return r.json(); })
      .then(j => Object.fromEntries(j.keys.map(k => [k.kid, crypto.createPublicKey({ key: k, format: 'jwk' })])))
      .catch(err => { jwksPromise = null; throw err; });
  }
  return jwksPromise;
}

const b64urlDecode = s => Buffer.from(String(s).replace(/-/g, '+').replace(/_/g, '/'), 'base64');
const b64urlEncode = buf => Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** Returns the token's claims if it is a valid, unexpired Cognito ID token for this app; otherwise null. */
async function verifyIdToken(token, cfg) {
  const parts = String(token || '').split('.');
  if (parts.length !== 3) return null;
  let header, claims;
  try {
    header = JSON.parse(b64urlDecode(parts[0]).toString('utf8'));
    claims = JSON.parse(b64urlDecode(parts[1]).toString('utf8'));
  } catch (e) { return null; }
  if (header.alg !== 'RS256' || !header.kid) return null;
  let keys = await getKeys(cfg);
  if (!keys[header.kid]) { jwksPromise = null; keys = await getKeys(cfg); } // Cognito rotated its keys
  const key = keys[header.kid];
  if (!key) return null;
  const ok = crypto.verify('RSA-SHA256', Buffer.from(parts[0] + '.' + parts[1]), key, b64urlDecode(parts[2]));
  if (!ok) return null;
  const now = Math.floor(Date.now() / 1000);
  if (claims.iss !== issuer(cfg) || claims.aud !== cfg.clientId || claims.token_use !== 'id' || !(claims.exp > now)) return null;
  return claims;
}

function parseCookies(headers) {
  const out = {};
  for (const h of headers.cookie || []) {
    for (const part of h.value.split(';')) {
      const i = part.indexOf('=');
      if (i > 0) out[part.slice(0, i).trim()] = part.slice(i + 1).trim();
    }
  }
  return out;
}

const cookie = (name, value, maxAge) =>
  `${name}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${Math.max(0, Math.floor(maxAge))}`;

function response(status, { location, cookies = [], html } = {}) {
  const headers = {
    'cache-control': [{ key: 'Cache-Control', value: 'no-store' }],
  };
  if (location) headers.location = [{ key: 'Location', value: location }];
  if (cookies.length) headers['set-cookie'] = cookies.map(v => ({ key: 'Set-Cookie', value: v }));
  const res = { status: String(status), statusDescription: { 200: 'OK', 302: 'Found', 400: 'Bad Request', 500: 'Internal Server Error' }[status] || 'OK', headers };
  if (html) {
    headers['content-type'] = [{ key: 'Content-Type', value: 'text/html; charset=utf-8' }];
    res.body = html;
  }
  return res;
}

const page = (title, text, linkText) => `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#e7e4df;color:#141210;font:17px/1.5 system-ui,sans-serif}main{background:#fff;border:1.5px solid #141210;padding:32px;max-width:420px;margin:16px}h1{font-size:26px;margin:0 0 8px}a{display:inline-block;margin-top:14px;background:#141210;color:#fff;padding:10px 18px;text-decoration:none;font-weight:600}</style>
</head><body><main><h1>${title}</h1><p>${text}</p><a href="/">${linkText}</a></main></body></html>`;

function safeReturnPath(p) {
  return typeof p === 'string' && p.startsWith('/') && !p.startsWith('//') && !p.startsWith('/_auth/') ? p : '/';
}

async function handleCallback(request, cfg, cookies, base) {
  const q = new URLSearchParams(request.querystring || '');
  const code = q.get('code');
  const [nonce, encodedPath] = String(cookies[STATE_COOKIE] || '').split('.');
  if (!code || !nonce || q.get('state') !== nonce) {
    return response(400, { html: page('Sign-in expired', 'That sign-in link is no longer valid. Please sign in again.', 'Sign in'), cookies: [cookie(STATE_COOKIE, '', 0)] });
  }
  const tokenRes = await fetch(`https://${cfg.domain}/oauth2/token`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      Authorization: 'Basic ' + Buffer.from(`${cfg.clientId}:${cfg.clientSecret}`).toString('base64'),
    },
    body: new URLSearchParams({ grant_type: 'authorization_code', client_id: cfg.clientId, code, redirect_uri: `${base}/_auth/callback` }).toString(),
  });
  const tokens = tokenRes.ok ? await tokenRes.json() : {};
  const claims = await verifyIdToken(tokens.id_token, cfg);
  if (!claims) {
    return response(400, { html: page('Could not sign you in', 'Cognito did not return a valid login. Please try again.', 'Try again'), cookies: [cookie(STATE_COOKIE, '', 0)] });
  }
  let returnPath = '/';
  try { returnPath = safeReturnPath(b64urlDecode(encodedPath || '').toString('utf8')); } catch (e) { /* keep '/' */ }
  const maxAge = claims.exp - Math.floor(Date.now() / 1000);
  return response(302, { location: `${base}${returnPath}`, cookies: [cookie(ID_COOKIE, tokens.id_token, maxAge), cookie(STATE_COOKIE, '', 0)] });
}

exports.handler = async event => {
  const request = event.Records[0].cf.request;
  const host = request.headers.host[0].value;
  const base = `https://${host}`;
  try {
    const cfg = await getConfig();
    const cookies = parseCookies(request.headers);

    if (request.uri === '/_auth/callback') return await handleCallback(request, cfg, cookies, base);

    if (request.uri === '/_auth/signed-out') {
      return response(200, { html: page('Signed out', 'You have signed out of the OD Form Generator.', 'Sign in again') });
    }

    if (request.uri === '/_auth/logout') {
      const logout = `https://${cfg.domain}/logout?client_id=${encodeURIComponent(cfg.clientId)}&logout_uri=${encodeURIComponent(`${base}/_auth/signed-out`)}`;
      return response(302, { location: logout, cookies: [cookie(ID_COOKIE, '', 0)] });
    }

    if (await verifyIdToken(cookies[ID_COOKIE], cfg)) return request; // signed in: serve the file

    // Not signed in: remember where they were going and send them to Cognito.
    const nonce = b64urlEncode(crypto.randomBytes(16));
    const wanted = safeReturnPath(request.uri + (request.querystring ? `?${request.querystring}` : ''));
    const authorize = `https://${cfg.domain}/oauth2/authorize?` + new URLSearchParams({
      response_type: 'code', client_id: cfg.clientId, redirect_uri: `${base}/_auth/callback`, scope: 'openid email', state: nonce,
    }).toString();
    return response(302, { location: authorize, cookies: [cookie(STATE_COOKIE, `${nonce}.${b64urlEncode(wanted)}`, 600)] });
  } catch (err) {
    console.error('auth error', err);
    return response(500, { html: page('Something went wrong', 'The sign-in service could not be reached. Please try again in a moment.', 'Try again') });
  }
};
