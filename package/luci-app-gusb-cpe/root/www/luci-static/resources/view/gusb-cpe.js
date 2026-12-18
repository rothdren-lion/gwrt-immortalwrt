'use strict';
'require view';
return view.extend({
  render: function() {
    return E('div', {}, [
      E('h2', {}, 'gusb-cpe'),
      E('div', { 'class': 'cbi-section-descr' }, 'USB 共享上网：手机打开 USB 网络共享并连接本路由器后，勾选页面内的开关。'),
      E('iframe', { 'src': '/cgi-bin/gusb-cpe', 'style': 'width:100%;height:calc(100vh - 190px);min-height:620px;border:0;border-radius:12px;background:transparent;' })
    ]);
  },
  handleSaveApply: null,
  handleSave: null,
  handleReset: null
});
