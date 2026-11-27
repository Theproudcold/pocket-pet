import { describe, expect, it } from 'vitest';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { createBridgeServer } from '../src/server.js';
import {
  BRIDGE_APP_VERSION,
  GITHUB_RELEASES_URL,
  checkBridgeUpdate,
  compareSemVer,
  isTrustedGithubReleaseUrl,
  parseSemVer,
} from '../src/updateCheck.js';

describe('desktop bridge GitHub update check', () => {
  it('parses and compares semver strings and enforces trusted GitHub URLs', () => {
    const v010 = parseSemVer('v0.1.0')!;
    const v020 = parseSemVer('0.2.0')!;
    const v020Rc = parseSemVer('0.2.0-rc.1')!;

    expect(compareSemVer(v020, v010)).toBeGreaterThan(0);
    expect(compareSemVer(v020, v020Rc)).toBeGreaterThan(0);
    expect(isTrustedGithubReleaseUrl(`${GITHUB_RELEASES_URL}/tag/v0.2.0`)).toBe(true);
    expect(isTrustedGithubReleaseUrl('https://github.com/other/pocket-pet/releases')).toBe(false);
    expect(isTrustedGithubReleaseUrl('http://github.com/Theproudcold/pocket-pet/releases')).toBe(false);
  });

  it('detects newer release via checkBridgeUpdate and ignores untrusted html_url', async () => {
    const res = await checkBridgeUpdate({
      currentVersion: '0.1.0',
      fetchImpl: async () =>
        new Response(
          JSON.stringify({
            tag_name: 'v0.3.0',
            name: 'Pocket Pet v0.3.0',
            body: '新增自动更新说明',
            html_url: 'https://evil.example/fake-release',
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        ),
    });

    expect(res.ok).toBe(true);
    expect(res.hasUpdate).toBe(true);
    expect(res.latestVersion).toBe('0.3.0');
    expect(res.releaseUrl).toBe(GITHUB_RELEASES_URL);
  });

  it('exposes GET /v1/update-check, version in /v1/diagnostics, and GitHub link in console HTML', async () => {
    const config = loadOrCreateBridgeConfig({
      bearerToken: 'pp_update_test_token',
      persistToDisk: false,
    });
    const server = createBridgeServer({
      config,
      updateFetch: async () =>
        new Response(
          JSON.stringify({
            tag_name: `v${BRIDGE_APP_VERSION}`,
            name: `Pocket Pet v${BRIDGE_APP_VERSION}`,
            html_url: `${GITHUB_RELEASES_URL}/tag/v${BRIDGE_APP_VERSION}`,
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        ),
    });

    try {
      const htmlRes = await server.app.inject({
        method: 'GET',
        url: '/console',
        remoteAddress: '127.0.0.1',
      });
      expect(htmlRes.statusCode).toBe(200);
      expect(htmlRes.body).toContain(GITHUB_RELEASES_URL);
      expect(htmlRes.body).toContain('btn-check-update');

      const diagRes = await server.app.inject({
        method: 'GET',
        url: '/v1/diagnostics',
        remoteAddress: '127.0.0.1',
        headers: { authorization: 'Bearer pp_update_test_token' },
      });
      expect(diagRes.statusCode).toBe(200);
      const diag = diagRes.json();
      expect(diag.version).toBe(BRIDGE_APP_VERSION);
      expect(diag.githubReleasesUrl).toBe(GITHUB_RELEASES_URL);

      const updRes = await server.app.inject({
        method: 'GET',
        url: '/v1/update-check',
        remoteAddress: '127.0.0.1',
        headers: { authorization: 'Bearer pp_update_test_token' },
      });
      expect(updRes.statusCode).toBe(200);
      const upd = updRes.json();
      expect(upd.ok).toBe(true);
      expect(upd.hasUpdate).toBe(false);
      expect(upd.currentVersion).toBe(BRIDGE_APP_VERSION);
    } finally {
      await server.stop();
    }
  });
});
