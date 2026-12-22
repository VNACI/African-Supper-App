const repository = 'https://api.github.com/repos/VNACI/African-Supper-App';
const releasesBase = 'https://github.com/VNACI/African-Supper-App/releases';
export const releasesEndpoint = `${repository}/releases?per_page=100`;

export function verifiedReleases(releases) {
  if (!Array.isArray(releases)) return [];
  const builds = new Map();
  for (const release of releases) {
    if (!release || release.draft !== false) continue;
    const match = /^Echo Android build (\d{1,8})$/i.exec(release.name ?? '');
    if (!match) continue;
    const build = Number(match[1]);
    const asset = Array.isArray(release.assets) ? release.assets.find(candidate =>
      candidate?.state === 'uploaded' &&
      (candidate.name === 'app-release.apk' || candidate.name === `Echo-Android-${build}.apk` || candidate.name === 'Sankofa-Connect.apk')
    ) : null;
    if (!asset || builds.has(build)) continue;
    const url = `${releasesBase}/download/${release.tag_name}/${asset.name}`;
    if (asset.browser_download_url !== url || !/^sha256:[a-f0-9]{64}$/i.test(asset.digest ?? '') ||
      !Number.isSafeInteger(asset.size) || asset.size <= 0 ||
      !Number.isFinite(Date.parse(release.published_at))) continue;
    builds.set(build, {
      build, url, notes: `${releasesBase}/tag/${release.tag_name}`,
      prerelease: release.prerelease !== false, size: asset.size, digest: asset.digest.slice(7),
      date: release.published_at, body: typeof release.body === 'string' ? release.body.slice(0, 12000) : '',
    });
  }
  return [...builds.values()].sort((a, b) => b.build - a.build);
}

export function noteSections(body) {
  const sections = [];
  let current = {title: 'Release notes', lines: []};
  for (const source of (body ?? '').split(/\r?\n/)) {
    if (sections.length >= 10) break;
    const line = source.trim();
    if (!line) continue;
    const heading = /^#{1,6}\s+(.+)$/.exec(line);
    if (heading) {
      if (current.lines.length) sections.push(current);
      current = {title: heading[1].slice(0, 100), lines: []};
    } else if (current.lines.length < 20) {
      const text = line.replace(/^[-*+]\s+/, '')
        .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
        .replace(/[*`]/g, '');
      current.lines.push(text.slice(0, 1200));
    }
  }
  if (current.lines.length && sections.length < 10) sections.push(current);
  return sections;
}
