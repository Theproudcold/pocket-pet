// 只注入一次性离线副本。沿生产推送与宿主事件入口生成画面，不调用内部渲染方法。
let hostCalls = 0;
window.maml = {
  getString() { hostCalls++; return ''; },
  putString() { hostCalls++; },
  doAction() { hostCalls++; },
};
const now = new Date(2026, 11, 15, 8, 8).getTime();
Date.now = () => now;

window.addEventListener('DOMContentLoaded', () => {
  const { snapshot, scenes, columns, width, height, survey } = window.rearCheck;
  const sheet = document.createDocumentFragment();
  const panel = document.getElementById('rearCanvas');
  const check = (ok, reason) => {
    if (!ok) throw new Error(reason);
  };
  const fail = error => {
    document.body.style.background = 'red';
    document.body.replaceChildren('REAR_CHECK_ERROR ' + index + ' ' + error.message);
  };
  let index = 0;
  try {
    snapshot.events.lastTickAt = now;
    snapshot.activity = { type: 'idle', startedAt: 0, endsAt: 0 };
    snapshot.pendingDeadlines = [now + 60_000, now + 60_000];
    snapshot.pendingDecisions[0].expiresAt = now + 60_000;
    for (const { pet, form, calibration, sx, sy } of scenes) {
      window.__setAod(0);
      window.__POCKET_PET_PUSH_SNAPSHOT__(JSON.stringify({
        ...snapshot, revision: index + 1, delivery: index + 1,
        pet: { ...snapshot.pet, ...pet },
        calibration: { ...snapshot.calibration, ...calibration },
      }));
      check(panel.dataset.display === 'active' && panel.dataset.styleMode === calibration.styleMode,
        '亮屏样式或同步失败');
      // 将每次息屏的随机平移固定在指定边界，其余时间恢复浏览器随机源。
      const random = Math.random;
      const shifts = [sx, sy];
      try {
        Math.random = () => ((shifts.shift() ?? 0) + 6.5) / 13;
        window.__setAod(1);
      } finally {
        Math.random = random;
      }
      const aod = calibration.aodEnabled;
      check(panel.dataset.display === (aod ? 'aod' : 'black'), '息屏模式错误');
      const svg = panel.querySelector('svg.aod-art');
      if (aod) {
        check(svg?.dataset.aodForm === form, '线稿不符 ' + svg?.dataset.aodForm);
        check(panel.querySelector('#clockTime').textContent === '08:08', '时钟错误');
        const matrix = new DOMMatrix(getComputedStyle(panel.querySelector('#stageContent')).transform);
        check(matrix.e === calibration.offsetX + sx && matrix.f === calibration.offsetY + sy,
          '校准或随机平移错误');
      }
      // 先收集再挂载，避免重复 id 干扰生产代码。去除为铺满浏览器视口添加的外层缩放。
      const cell = (survey ? svg : panel).cloneNode(true);
      Object.assign(cell.style, {
        position: 'absolute', transform: 'none',
        left: (index % columns) * width + 'px', top: Math.floor(index / columns) * height + 'px',
        width: width + 'px', height: height + 'px',
      });
      sheet.append(cell);
      index++;
    }
    if (!survey) {
      document.body.replaceChildren(sheet);
      return;
    }

    // 保留最后一个真实舞台，让 Chrome 虚拟时间跨过整分。只允许改变时钟文本。
    const calls = hostCalls;
    const art = panel.querySelector('svg.aod-art');
    Date.now = () => now + 60_000;
    setTimeout(() => {
      try {
        check(panel.querySelector('#clockTime').textContent === '08:09', '分钟时钟未更新');
        check(hostCalls === calls && art === panel.querySelector('svg.aod-art'),
          '分钟更新触发业务调用或替换线稿');
        document.body.replaceChildren(sheet);
      } catch (error) {
        fail(error);
      }
    }, 60_100);
  } catch (error) {
    fail(error);
  }
});
