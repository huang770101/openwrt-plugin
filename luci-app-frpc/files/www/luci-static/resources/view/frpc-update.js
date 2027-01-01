'use strict';
'require view';
'require fs';

		function buildUpdatePane() {
			const statusEl = E('div', { style: 'margin:6px 0' });
			const infoEl = E('div', { style: 'margin:6px 0; font-weight:bold' });
			const btnCheck = E('button', { 'class': 'btn cbi-button cbi-button-action' }, _('检查更新'));
			const btnApply = E('button', { 'class': 'btn cbi-button cbi-button-positive', 'style': 'display:none;margin-left:8px' });
			let pollTimer = null;
			let pollCount = 0;
			let targetVer = '';

			function setStatus(msg) { statusEl.textContent = msg; }

			function doCheck() {
				btnCheck.disabled = true;
				btnApply.style.display = 'none';
				setStatus(_('正在查询 frp 官网最新版本…'));
				infoEl.textContent = '';
				return fs.exec('/usr/bin/frpc-update.sh', ['check']).then(function (r) {
					let d = {};
					try { d = JSON.parse(r.stdout || '{}'); } catch (e) {}
					if (d.error) { setStatus(_('查询失败：') + d.error); return; }
					infoEl.textContent = _('当前版本：') + (d.current || _('未知')) + '　' + _('官网最新：') + d.latest;
					if (d.update) {
						targetVer = d.latest;
						btnApply.textContent = _('更新到 ') + d.latest;
						btnApply.style.display = '';
						setStatus(_('发现新版本，点上面的按钮在线升级（自动走 apk 账本安装，配置不受影响）'));
					} else {
						setStatus(_('已是最新版本'));
					}
				}).catch(function () {
					setStatus(_('查询失败：无法执行更新脚本（检查权限或稍后重试）'));
				}).finally(function () { btnCheck.disabled = false; });
			}

			function pollStatus() {
				pollCount++;
				return fs.read('/tmp/frpc-update.json').then(function (r) {
					let d = {};
					try { d = JSON.parse((r && r.data) || r || '{}'); } catch (e) {}
					if (d.done) {
						clearInterval(pollTimer);
						setStatus(_('更新完成！当前 frpc 版本：') + (d.version || targetVer));
						infoEl.textContent = _('当前版本：') + (d.version || targetVer);
						btnApply.style.display = 'none';
						btnApply.disabled = false;
						return;
					}
					if (d.error) {
						clearInterval(pollTimer);
						setStatus(_('更新失败：') + d.error + _('（详情见设备 /tmp/frpc-update.log）'));
						btnApply.disabled = false;
						return;
					}
					const steps = {
						download: _('正在下载官方包…'),
						extract: _('正在解压…'),
						tool: _('正在准备打包工具…'),
						pack: _('正在现场打包 apk…'),
						install: _('正在通过 apk 账本安装…'),
						restart: _('正在重启 frpc 服务…')
					};
					if (d.step) setStatus(steps[d.step] || d.step);
				});
			}

			function doApply() {
				btnApply.disabled = true;
				setStatus(_('正在启动更新…'));
				/* 点火三步：写请求文件 -> procd 服务启动（秒回，长任务由 procd 托管）-> 轮询进度。
				   不能用 fs.exec 直接跑后台任务：rpcd 等 pipe EOF，会被任何后台子进程卡死。 */
				return fs.write('/tmp/frpc-update.json.req', JSON.stringify({ version: targetVer }))
					.then(function () {
						return fs.exec('/etc/init.d/frpc-update', ['start']);
					})
					.then(function () {
						pollTimer = setInterval(pollStatus, 2000);
					})
					.catch(function (e) {
						const reason = (e && e.message) ? e.message : '';
						if (reason.indexOf(' Permission denied') !== -1 || reason.indexOf('ACCESS_DENIED') !== -1)
							setStatus(_('无法启动更新任务：权限不足——请退出重新登录后重试（安装/升级插件后需要重新登录）'));
						else
							setStatus(_('无法启动更新任务：') + (reason || _('未知原因，请重新登录后重试')));
						btnApply.disabled = false;
					});
			}

			btnCheck.addEventListener('click', doCheck);
			btnApply.addEventListener('click', doApply);

			return E('div', { style: 'padding-left:32px' }, [
				E('div', { style: 'margin:6px 0' }, [btnCheck, btnApply]),
				infoEl,
				statusEl
			]);
		}


return view.extend({
	render() {
		return Promise.resolve(E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('frp 客户端更新')),
			buildUpdatePane()
		]));
	}
});
