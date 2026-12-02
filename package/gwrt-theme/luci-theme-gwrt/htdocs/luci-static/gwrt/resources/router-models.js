/* The GWRT dashboard uses only the supplied router photographs. */
(function () {
  'use strict';

  var files = Object.create(null);

  function normalize(value) {
    return typeof value === 'string' ? value.toLowerCase()
      .replace(/\s*[(（](?:openwrt\s+u-?boot\s+layout|stock\s+layout|ubi)[)）]\s*$/, '')
      .replace(/[\s,._-]+/g, '') : '';
  }

  function register(file, models, brands) {
    models.forEach(function(model) {
      brands.forEach(function(brand) { files[normalize(brand + model)] = file; });
    });
  }

  // Short aliases after @ inherit the full model prefix from the filename.
  var jdcloud = ['', 'jdcloud', 'jdc', '京东云'];
  register('jdcloud-re-cs-03.png', ['re-cs-03', 're-cs-03u', 'cs-03', 'cs-03u'], jdcloud);
  register('jdcloud-re-cs-05.png', ['re-cs-05', 're-cs-06', 'cs-05', 'cs-06'], jdcloud);
  register('jdcloud-re-cs-07.png', ['re-cs-07', 're-cs-08', 'cs-07', 'cs-08'], jdcloud);
  register('jdcloud-re-cp-02.png', ['re-cp-02', 'cp-02'], jdcloud);
  register('h3c-nx30pro.png', ['nx30 pro', 'magic nx30 pro'], ['', 'h3c', '新华三']);
  register('hg5585f.png', ['hg5585f', 'hg5585f-ct', 'hg5585f-cu'], ['', 'fiberhome', '烽火']);
  register('qihoo-360t7.png', ['360t7', '360t7-ubi'], ['', 'qihoo', '奇虎']);

  window.gwrtRouterImage = function(device) {
    var values = [];
    if (typeof device === 'string') {
      values = [device];
    } else if (device) {
      var board = device.board || {};
      values = [device.board_name, board.board_name, device.model, board.model].filter(normalize);
      if (!values.length) values = [device.hostname, device.name];
    }
    for (var i = 0; i < values.length; i++) {
      var file = files[normalize(values[i])];
      if (file) return '/luci-static/gwrt/img/routers/' + file;
    }
    return '';
  };
}());
