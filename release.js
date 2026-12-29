// 静态 HTML 默认链接到 GitHub 的最新发布页。只有版本和附件相符才切换到 DMG。
(async () => {
  const repo = 'hisashichin/Linnet';
  const releases = 'https://github.com/'+repo+'/releases/';
  try {
    const response = await fetch('https://api.github.com/repos/'+repo+'/releases/latest', {
      credentials:'omit',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(5000)
    });
    if (!response.ok) return;
    const release = await response.json();
    const tag = release.tag_name;
    if (release.draft || release.prerelease || !/^v?\d+\.\d+\.\d+$/.test(tag)) return;
    const version = tag.replace(/^v/,'');
    document.querySelectorAll('[data-release="version"]').forEach(el=>el.textContent='v'+version);
    document.querySelectorAll('[data-tag]').forEach(el=>el.href=releases+'tag/'+tag);
    const files = release.assets.filter(a=>a.state==='uploaded' && a.size>0 && /\.dmg$/i.test(a.name));
    const dmg = files.find(a=>a.name==='Linnet-'+version+'.dmg') || (files.length===1 && files[0]);
    if(!dmg || !dmg.browser_download_url.startsWith(releases+'download/'+tag+'/')) return;
    document.querySelectorAll('[data-download]').forEach(a=>a.href=dmg.browser_download_url);
    document.querySelectorAll('[data-release="size"]').forEach(el=>{
      el.textContent='DMG · '+Math.round(dmg.size/1e6)+' MB';
    });
  } catch {
    // 网络不可用或请求受限时，保留官方发布页入口。
  }
})();
