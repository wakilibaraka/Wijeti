(function(){function r(e,n,t){function o(i,f){if(!n[i]){if(!e[i]){var c="function"==typeof require&&require;if(!f&&c)return c(i,!0);if(u)return u(i,!0);var a=new Error("Cannot find module '"+i+"'");throw a.code="MODULE_NOT_FOUND",a}var p=n[i]={exports:{}};e[i][0].call(p.exports,function(r){var n=e[i][1][r];return o(n||r)},p,p.exports,r,e,n,t)}return n[i].exports}for(var u="function"==typeof require&&require,i=0;i<t.length;i++)o(t[i]);return o}return r})()({1:[function(require,module,exports){
var UebersichtServer, args, cors_host, cors_port, cors_proxy, e, handleError, options, parseArgs, path, port, publicPath, ref, ref1, ref2, ref3, ref4, ref5, server, settingsPath, widgetPath;

parseArgs = require('minimist');

UebersichtServer = require('./src/app.coffee');

cors_proxy = require('cors-anywhere');

path = require('path');

handleError = function(err) {
  console.log(err.message || err);
  throw err;
};

try {
  args = parseArgs(process.argv.slice(2));
  widgetPath = path.resolve(__dirname, (ref = (ref1 = args.d) != null ? ref1 : args.dir) != null ? ref : './widgets');
  port = (ref2 = (ref3 = args.p) != null ? ref3 : args.port) != null ? ref2 : 41416;
  settingsPath = path.resolve(__dirname, (ref4 = (ref5 = args.s) != null ? ref5 : args.settings) != null ? ref4 : './settings');
  publicPath = path.resolve(__dirname, './public');
  options = {
    loginShell: args['login-shell'],
    authToken: process.env.WIJETI_AUTH_TOKEN
  };
  server = UebersichtServer(Number(port), widgetPath, settingsPath, publicPath, options, function() {
    return console.log('server started on port', port);
  });
  server.on('close', handleError);
  server.on('error', handleError);
  cors_host = '127.0.0.1';
  cors_port = port + 1;
  cors_proxy.createServer({
    originWhitelist: ['http://127.0.0.1:' + port],
    requireHeader: ['origin'],
    removeHeaders: ['cookie']
  }).listen(cors_port, cors_host, function() {
    return console.log('CORS Anywhere on port', cors_port);
  });
} catch (error) {
  e = error;
  handleError(e);
}


},{"./src/app.coffee":8,"cors-anywhere":undefined,"minimist":undefined,"path":undefined}],2:[function(require,module,exports){
'use strict';

const WebSocket = require('ws');

module.exports = function MessageBus(options) {
  const wss = new WebSocket.Server(options);

  function broadcast(data) {
    wss.clients.forEach((client) => {
      if (client.readyState === WebSocket.OPEN) {
        client.send(data);
      }
    });
  }

  wss.on('connection', function connection(ws) {
    ws.on('message', broadcast);
  });

  wss.on('error', function handleError(err) {
    console.error(err);
  });

  return wss;
};

},{"ws":undefined}],3:[function(require,module,exports){
'use strict';

const path = require('path');
const fs = require('fs');

module.exports = function Settings(settingsDirPath) {
  const api = {};
  let settings;
  const settingsFile = path.join(settingsDirPath, 'WidgetSettings.json');

  initSettingsFile(settingsDirPath);

  function initSettingsFile(dirPath) {
    if (!fs.existsSync(dirPath)) {
      fs.mkdirSync(dirPath);
    }
  }

  api.load = function load() {
    let persistedSettings = {};
    try {
      persistedSettings = require(settingsFile);
    } catch (e) { /* do nothing */ }

    return persistedSettings;
  };

  api.persist = function persist(newSettings) {
    if (newSettings === settings && !inFlight) return;
    pending = newSettings;
    drain();
  };

  let inFlight = false;
  let pending = null;

  function drain() {
    if (inFlight || pending === null) return;
    const target = pending;
    pending = null;
    if (target === settings) return;

    inFlight = true;
    const tmpFile = `${settingsFile}.${process.pid}.${Date.now()}.tmp`;
    const payload = JSON.stringify(target);
    fs.writeFile(tmpFile, payload, (writeErr) => {
      if (writeErr) {
        console.log(writeErr);
        fs.unlink(tmpFile, () => {
          inFlight = false;
          drain();
        });
        return;
      }
      fs.rename(tmpFile, settingsFile, (renameErr) => {
        if (renameErr) {
          console.log(renameErr);
          fs.unlink(tmpFile, () => {
            inFlight = false;
            drain();
          });
          return;
        }
        settings = target;
        inFlight = false;
        drain();
      });
    });
  }

  return api;
};

},{"fs":undefined,"path":undefined}],4:[function(require,module,exports){
'use strict';

const WebSocket = typeof window !== 'undefined'
  ? window.WebSocket
  : require('ws');

let ws = null;
let isOpen = false;

const messageListeners = [];
const openListeners = [];

function handleWSOpen() {
  isOpen = true;
  openListeners.forEach((f) => f());
}

function handleWSCosed() {
  isOpen = false;
}

function handleMessage(data) {
  messageListeners.forEach((f) => f(data));
}

function handleError(err) {
  console.error(err);
}

exports.open = function open(url, options) {
  ws = typeof window !== 'undefined'
    ? new WebSocket(url, ['ws'])
    : new WebSocket(url, ['ws'], Object.assign({origin: 'Übersicht'}, options || {}));

  if (ws.on) {
    ws.on('open', handleWSOpen);
    ws.on('close', handleWSCosed);
    ws.on('message', handleMessage);
    ws.on('error', handleError);
  } else {
    ws.onopen = handleWSOpen;
    ws.onclose = handleWSCosed;
    ws.onmessage = (e) => handleMessage(e.data);
    ws.onerror = handleError;
  }
};

exports.close = function close() {
  ws.close();
  ws = null;
};

exports.isOpen = function() {
  return ws && isOpen;
};

exports.onMessage = function onMessage(listener) {
  messageListeners.push(listener);
};

exports.onOpen = function onOpen(listener) {
  openListeners.push(listener);
};

exports.send = function send(data) {
  ws.send(data);
};


},{"ws":undefined}],5:[function(require,module,exports){
'use strict';

// middleware to serve the current state
module.exports = (store) => (req, res, next) => {
  if (req.url === '/state/') {
    res.end(JSON.stringify(store.getState()));
  } else {
    next();
  }
};

},{}],6:[function(require,module,exports){
'use strict';

const bundleWidget = require('./bundleWidget');
const fs = require('fs');

module.exports = function WidgetBundler() {
  const api = {};
  const bundles = {};

  api.push = function push(action, callback) {
    if (action && action.type) {
      action.type === 'added'
        ? addWidget(action.id, action.filePath, callback)
        : removeWidget(action.id, action.filePath, callback)
        ;
    }
  };

  api.close = function close() {
    for (var id in bundles) {
      bundles[id].close();
      delete bundles[id];
    }
  };

  api.get = function get(id) {
    return bundles[id] && bundles[id].widget ? bundles[id].widget.body : undefined;
  };

  function addWidget(id, filePath, emit) {
    if (!bundles[id]) {
      bundles[id] = WidgetBundle(id, filePath, (widget) => {
        emit({type: 'added', widget: widget});
      });
    }
  }

  function removeWidget(id, filePath, emit) {
    if (bundles[id]) {
      bundles[id].close();
      delete bundles[id];
      emit({type: 'removed', id: id});
    }
  }

  function WidgetBundle(id, filePath, callback) {
    const bundle = bundleWidget(id, filePath);
    const buildWidget = (paths = []) => {
      const widget = {
        id: id,
        filePath: filePath,
      };

      fs.access(filePath, fs.R_OK, (couldNotRead) => {
        if (couldNotRead) return;
        bundle.bundle((err, srcBuffer) => {
          if (err) {
            widget.error = errorJSON(filePath, err);
          } else {
            widget.body = srcBuffer.toString();
          }

          widget.mtime = fs.statSync(paths[0] || filePath).mtime;
          bundle.widget = widget;
          callback(widget);
        });
      });
    };

    bundle.on('update', buildWidget);
    buildWidget();
    return bundle;
  }

  function errorJSON(filePath, error) {
    if (!error._babel) {
      return JSON.stringify({
        line: error.line,
        column: error.column,
        path: filePath,
        lines: error.annotated,
        message: error.message,
      });
    }
    return JSON.stringify({
      line: error.loc.line,
      column: error.loc.column,
      lines: parseCodeFrame(error.codeFrame),
      path: filePath,
      message: error.message,
    });
  }

  function parseCodeFrame(codeFrame) {
    return codeFrame
      .split('\n')
      .map(l => {
        const [num, line] = l.split('|', 2);
        const lineNum = parseInt(num.replace(/^>/, ''), 10);
        return isNaN(lineNum) ? undefined : {lineNum: lineNum, line: line};
      })
      .filter(i => i);
  }

  return api;
};

},{"./bundleWidget":10,"fs":undefined}],7:[function(require,module,exports){
'use strict';

function addWidget(widget) {
  const {id, filePath, error, mtime} = widget;
  return {
    type: 'WIDGET_ADDED',
    payload: {id, filePath, error, mtime},
  };
}

exports.showWidget = function showWidget(id, impl) {
  return {
    type: 'WIDGET_LOADED',
    id: id,
    payload: impl,
  };
};

function removeWidget(id) {
  return {
    type: 'WIDGET_REMOVED',
    payload: id,
  };
}

exports.applyWidgetSettings = function applyWidgetSettings(id, settings) {
  return {
    type: 'WIDGET_SETTINGS_CHANGED',
    payload: { id: id, settings: settings },
  };
};

exports.get = function(widgetEvent) {
  switch (widgetEvent.type) {
    case 'added': return addWidget(widgetEvent.widget);
    case 'removed': return removeWidget(widgetEvent.id);
  };
};

},{}],8:[function(require,module,exports){
var CommandServer, MessageBus, Settings, StateServer, URL, WidgetBundler, actions, connect, disallowIFraming, dispatchToRemote, ensureSameHost, ensureSameOrigin, fs, http, listenToRemote, path, reducer, redux, resolveWidget, serveClient, serveCss, serveStatic, serveWidgets, sharedSocket, tokensMatch, watchDir;

connect = require('connect');

http = require('http');

serveStatic = require('serve-static');

path = require('path');

fs = require('fs');

URL = require('url').URL;

redux = require('redux');

tokensMatch = require('./authToken');

MessageBus = require('./MessageBus');

watchDir = require('./directory_watcher.coffee');

WidgetBundler = require('./WidgetBundler.js');

Settings = require('./Settings');

StateServer = require('./StateServer');

ensureSameHost = require('./ensureSameHost');

ensureSameOrigin = require('./ensureSameOrigin');

disallowIFraming = require('./disallowIFraming');

CommandServer = require('./command_server.coffee');

serveWidgets = require('./serveWidgets');

serveClient = require('./serveClient');

serveCss = require('./serveCss');

sharedSocket = require('./SharedSocket');

actions = require('./actions');

reducer = require('./reducer');

resolveWidget = require('./resolveWidget');

dispatchToRemote = require('./dispatch');

listenToRemote = require('./listen');

module.exports = function(port, widgetPath, settingsPath, publicPath, options, callback) {
  var action, allowedHost, allowedOrigin, authToken, bundler, host, id, messageBus, middleware, ref, ref1, ref2, server, settings, stopWatchingDir, store, value;
  options || (options = {});
  store = redux.createStore(reducer, {
    widgets: {},
    settings: {},
    screens: []
  });
  listenToRemote(function(action) {
    return store.dispatch(action);
  });
  widgetPath = fs.realpathSync(widgetPath).normalize();
  bundler = WidgetBundler(widgetPath);
  stopWatchingDir = watchDir(widgetPath, function(fileEvent) {
    if (fileEvent.filePath.replace(fileEvent.rootPath, '') === '/main.css') {
      dispatchToRemote({
        type: 'MASTER_STYLE_CHANGED'
      });
      return;
    }
    return bundler.push(resolveWidget(fileEvent), function(widgetEvent) {
      var action;
      action = actions.get(widgetEvent);
      if (action) {
        store.dispatch(action);
        return dispatchToRemote(action);
      }
    });
  });
  settings = Settings(settingsPath);
  ref = settings.load();
  for (id in ref) {
    value = ref[id];
    action = actions.applyWidgetSettings(id, value);
    store.dispatch(action);
    dispatchToRemote(action);
  }
  store.subscribe(function() {
    return settings.persist(store.getState().settings);
  });
  host = "127.0.0.1";
  messageBus = null;
  allowedHost = host + ":" + port;
  allowedOrigin = "http://" + allowedHost;
  authToken = (ref1 = (ref2 = options.authToken) != null ? ref2 : process.env.WIJETI_AUTH_TOKEN) != null ? ref1 : '';
  middleware = connect().use(disallowIFraming).use(ensureSameHost(allowedHost)).use(ensureSameOrigin(allowedOrigin)).use(CommandServer(widgetPath, options.loginShell, authToken)).use(StateServer(store)).use(serveWidgets(bundler, widgetPath)).use(serveStatic(publicPath)).use(serveStatic(widgetPath)).use(serveCss(widgetPath)).use(serveClient(publicPath));
  server = http.createServer(middleware);
  server.keepAliveTimeout = 35000;
  server.listen(port, host, function(err) {
    var e, wsOptions;
    try {
      if (err) {
        return server.emit('error', err);
      }
      messageBus = MessageBus({
        server: server,
        verifyClient: function(info) {
          var headerToken, queryToken;
          if (!(info.req.headers.host === allowedHost && (info.origin === allowedOrigin || info.origin === 'Übersicht'))) {
            return false;
          }
          if (!authToken) {
            return true;
          }
          headerToken = info.req.headers['x-wijeti-token'];
          queryToken = null;
          try {
            queryToken = new URL(info.req.url || '/', "http://" + allowedHost).searchParams.get('token');
          } catch (error) {
            queryToken = null;
          }
          return tokensMatch(authToken, headerToken || queryToken);
        }
      });
      wsOptions = authToken ? {
        headers: {
          'X-Wijeti-Token': authToken
        }
      } : void 0;
      sharedSocket.open("ws://" + host + ":" + port, wsOptions);
      return typeof callback === "function" ? callback() : void 0;
    } catch (error) {
      e = error;
      return server.emit('error', e);
    }
  });
  return {
    close: function(cb) {
      stopWatchingDir();
      bundler.close();
      server.close();
      sharedSocket.close();
      return messageBus.close(cb);
    },
    on: function(ev, handler) {
      return server.on(ev, handler);
    }
  };
};


},{"./MessageBus":2,"./Settings":3,"./SharedSocket":4,"./StateServer":5,"./WidgetBundler.js":6,"./actions":7,"./authToken":9,"./command_server.coffee":11,"./directory_watcher.coffee":12,"./disallowIFraming":13,"./dispatch":14,"./ensureSameHost":15,"./ensureSameOrigin":16,"./listen":17,"./reducer":18,"./resolveWidget":19,"./serveClient":20,"./serveCss":21,"./serveWidgets":22,"connect":undefined,"fs":undefined,"http":undefined,"path":undefined,"redux":undefined,"serve-static":undefined,"url":undefined}],9:[function(require,module,exports){
'use strict';

const crypto = require('crypto');

module.exports = function tokensMatch(expected, actual) {
  if (!expected) return true;
  if (typeof actual !== 'string' || actual.length === 0) return false;
  const expectedBuf = Buffer.from(expected, 'utf8');
  const actualBuf = Buffer.from(actual, 'utf8');
  if (expectedBuf.length !== actualBuf.length) return false;
  return crypto.timingSafeEqual(expectedBuf, actualBuf);
};

},{"crypto":undefined}],10:[function(require,module,exports){
const browserify = require('browserify');
const watchify = require('./watchify');
const widgetify = require('./widgetify');
const coffeeify = require('coffeeify');
const babelify = require('babelify');
const jsxTransform = require('@babel/preset-react');
const restSpreadTransform = require('@babel/plugin-proposal-object-rest-spread');
const emotion = require('babel-plugin-emotion');
const envPreset = require('@babel/preset-env');
const through = require('through2');

function wrapJSWidget() {
  let start = true;
  function write(chunk, enc, next) {
    if (start) {
      this.push('({');
      start = false;
    }
    next(null, chunk);
  }
  function end(next) {
    this.push('})');
    next();
  }

  return through(write, end);
}

module.exports = function bundleWidget(id, filePath) {
  const isJsxWidget = filePath.match(/\.jsx$/);
  const bundle = browserify(filePath, {
    detectGlobals: false,
    cache: {},
    packageCache: {},
    debug: isJsxWidget,
  });

  bundle.plugin(watchify);
  bundle.require(filePath, {expose: id});
  bundle.external('uebersicht');

  if (filePath.match(/\.coffee$/)) {
    bundle.transform(coffeeify, {
      bare: true,
      header: false,
    });
    bundle.transform(widgetify, {id: id});
  } else if (isJsxWidget) {
    bundle.transform(babelify, {
      presets: [
        [envPreset, {targets: 'last 4 Safari versions', modules: 'commonjs'}],
        [jsxTransform, {pragma: 'html'}],
      ],
      plugins: [restSpreadTransform, emotion],
    });
  } else {
    bundle.transform(wrapJSWidget);
    bundle.transform(widgetify, {id: id});
  }
  return bundle;
};

},{"./watchify":23,"./widgetify":24,"@babel/plugin-proposal-object-rest-spread":undefined,"@babel/preset-env":undefined,"@babel/preset-react":undefined,"babel-plugin-emotion":undefined,"babelify":undefined,"browserify":undefined,"coffeeify":undefined,"through2":undefined}],11:[function(require,module,exports){
var spawn, tokensMatch;

spawn = require('child_process').spawn;

tokensMatch = require('./authToken');

module.exports = function(workingDir, useLoginShell, authToken) {
  var args;
  args = useLoginShell ? ['-l'] : [];
  return function(req, res, next) {
    var closed, setStatusOnce, shell;
    if (!(req.method === 'POST' && req.url === '/run/')) {
      return next();
    }
    if (authToken && !tokensMatch(authToken, req.headers['x-wijeti-token'])) {
      res.writeHead(403);
      res.end('forbidden');
      return;
    }
    shell = spawn('bash', args, {
      cwd: workingDir
    });
    closed = false;
    setStatusOnce = function(status) {
      if (closed || res.writableEnded) {
        return;
      }
      res.writeHead(status);
      return setStatusOnce = function() {};
    };
    shell.stdin.on('error', function() {});
    shell.stderr.on('data', function(d) {
      setStatusOnce(500);
      if (!(closed || res.writableEnded)) {
        return res.write(d);
      }
    });
    shell.stdout.on('data', function(d) {
      setStatusOnce(200);
      if (!(closed || res.writableEnded)) {
        return res.write(d);
      }
    });
    shell.on('error', function(err) {
      setStatusOnce(500);
      if (!(closed || res.writableEnded)) {
        res.write(err.message);
      }
      if (!(closed || res.writableEnded)) {
        return res.end();
      }
    });
    shell.on('close', function() {
      setStatusOnce(200);
      if (!(closed || res.writableEnded)) {
        return res.end();
      }
    });
    res.on('close', function() {
      closed = true;
      if (!res.writableEnded) {
        return shell.kill('SIGTERM');
      }
    });
    req.on('data', function(chunk) {
      if (shell.stdin.writable) {
        return shell.stdin.write(chunk);
      }
    });
    return req.on('end', function() {
      if (shell.stdin.writable) {
        shell.stdin.write('\n');
        return shell.stdin.end();
      }
    });
  };
};


},{"./authToken":9,"child_process":undefined}],12:[function(require,module,exports){
var fs, fsevents, paths;

paths = require('path');

fs = require('fs');

fsevents = require('fsevents');

module.exports = function(directoryPath, callback) {
  var api, close, closed, findFiles, foundPaths, getPathType, init, registerFile, stopWatching, unregisterFiles;
  api = {};
  foundPaths = {};
  closed = true;
  stopWatching = null;
  init = function() {
    if (!fs.existsSync(directoryPath)) {
      throw new Error("could not find " + directoryPath);
    }
    closed = false;
    stopWatching = fsevents.watch(directoryPath, function(filePath, flags, id) {
      var info;
      if (closed) {
        return;
      }
      info = fsevents.getInfo(filePath, flags, id);
      switch (info.event) {
        case 'modified':
        case 'created':
          return findFiles(filePath, info.type, registerFile);
        case 'deleted':
          return unregisterFiles(filePath);
        case 'moved':
          unregisterFiles(filePath);
          return findFiles(filePath, info.type, registerFile);
      }
    });
    console.log('watching', directoryPath);
    findFiles(directoryPath, 'directory', registerFile);
    return close;
  };
  close = function() {
    closed = true;
    return typeof stopWatching === "function" ? stopWatching() : void 0;
  };
  registerFile = function(filePath) {
    filePath = filePath.normalize();
    foundPaths[filePath] = true;
    return callback({
      type: 'added',
      filePath: filePath.normalize(),
      rootPath: directoryPath
    });
  };
  unregisterFiles = function(targetPath) {
    var filePath, i, len, prefix, ref, results;
    targetPath = targetPath.normalize();
    prefix = targetPath.endsWith(paths.sep) ? targetPath : targetPath + paths.sep;
    ref = Object.keys(foundPaths);
    results = [];
    for (i = 0, len = ref.length; i < len; i++) {
      filePath = ref[i];
      if (!(filePath === targetPath || filePath.indexOf(prefix) === 0)) {
        continue;
      }
      delete foundPaths[filePath];
      results.push(callback({
        type: 'removed',
        filePath: filePath,
        rootPath: directoryPath
      }));
    }
    return results;
  };
  findFiles = function(path, type, onFound) {
    if (type === 'file') {
      return onFound(path);
    } else {
      return fs.readdir(path, function(err, subPaths) {
        var fullPath, i, len, results, subPath;
        if (err) {
          return console.log(err);
        }
        results = [];
        for (i = 0, len = subPaths.length; i < len; i++) {
          subPath = subPaths[i];
          fullPath = paths.join(path, subPath);
          results.push(getPathType(fullPath, function(p, t) {
            return findFiles(p, t, onFound);
          }));
        }
        return results;
      });
    }
  };
  getPathType = function(path, callback) {
    return fs.stat(path, function(err, stat) {
      var type;
      if (err) {
        return console.log(err);
      }
      type = stat.isDirectory() ? 'directory' : 'file';
      return callback(path, type);
    });
  };
  return init();
};


},{"fs":undefined,"fsevents":undefined,"path":undefined}],13:[function(require,module,exports){
module.exports = function disallowIFraming(req, res, next) {
  res.setHeader('X-Frame-Options', 'sameorigin');
  next();
};

},{}],14:[function(require,module,exports){
'use strict';

const ws = require('./SharedSocket');
const queuedMessages = [];

function drainQueuedMessages() {
  queuedMessages.forEach((m) => ws.send(m));
  queuedMessages.length = 0;
}

ws.onOpen(drainQueuedMessages);

module.exports = function dispatch(message) {
  const serializedMessage = JSON.stringify(message);

  if (ws.isOpen()) {
    ws.send(serializedMessage);
  } else {
    queuedMessages.push(serializedMessage);
  }
};

},{"./SharedSocket":4}],15:[function(require,module,exports){
module.exports = function ensureSameHost(host) {
    return ((req, res, next) => {
        if (req.headers.host && req.headers.host === host) {
            return next()
        }
        res.writeHead(400)
        res.end()
    })
}

},{}],16:[function(require,module,exports){
module.exports = function ensureSameOrgin(origin) {
  const fromSameOrigin = (req) => {
    return req.method == 'GET' ||
      (req.headers.origin && req.headers.origin === origin);
  }

  return ((req, res, next) => {
    if (fromSameOrigin(req)) return next();
    res.writeHead(403);
    res.end();
  })
}

},{}],17:[function(require,module,exports){
'use strict';

const ws = require('./SharedSocket');
const listeners = [];

ws.onMessage(function handleMessage(data) {
  let message;
  try { message = JSON.parse(data); } catch (e) { null; }

  if (message) {
    listeners.forEach((f) => f(message));
  }
});

module.exports = function listen(callback) {
  listeners.push(callback);
};

},{"./SharedSocket":4}],18:[function(require,module,exports){
'use strict';

const defaultSettings = {
  showOnAllScreens: true,
  showOnMainScreen: false,
  showOnSelectedScreens: false,
  hidden: false,
  screens: [],
};

const handlers = {
  WIDGET_ADDED: (state, action) => {
    const widget = action.payload;
    const newWidgets = Object.assign({}, state.widgets, {
      [widget.id]: widget,
    });

    const settings = state.settings || {};
    const newSettings = settings[widget.id]
      ? state.settings
      : Object.assign({}, settings, {[widget.id]: defaultSettings});

    return Object.assign({}, state, {
      widgets: newWidgets,
      settings: newSettings,
    });
  },

  WIDGET_LOADED: (state, action) => {
    if (!state.widgets[action.id]) {
      return state;
    }
    const widget = Object.assign({}, state.widgets[action.id], {
      implementation: action.payload,
    });
    const newWidgets = Object.assign({}, state.widgets, {[widget.id]: widget});
    return Object.assign({}, state, {widgets: newWidgets});
  },

  WIDGET_REMOVED: (state, action) => {
    const id = action.payload;

    if (!state.widgets[id]) {
      return state;
    }

    const newWidgets = Object.assign({}, state.widgets);
    delete newWidgets[id];

    return Object.assign({}, state, {widgets: newWidgets});
  },

  WIDGET_SETTINGS_CHANGED: (state, action) => {
    const newSettings = Object.assign({}, state.settings, {
      [action.payload.id]: action.payload.settings,
    });

    return Object.assign({}, state, {settings: newSettings});
  },

  WIDGET_SET_TO_ALL_SCREENS: (state, action) => {
    return updateSettings(state, action.payload, {
      showOnAllScreens: true,
      showOnSelectedScreens: false,
      showOnMainScreen: false,
      hidden: false,
      screens: [],
    });
  },

  WIDGET_SET_TO_SELECTED_SCREENS: (state, action) => {
    return updateSettings(state, action.payload, {
      showOnSelectedScreens: true,
      showOnAllScreens: false,
      showOnMainScreen: false,
      hidden: false,
    });
  },

  WIDGET_SET_TO_MAIN_SCREEN: (state, action) => {
    return updateSettings(state, action.payload, {
      showOnSelectedScreens: false,
      showOnAllScreens: false,
      showOnMainScreen: true,
      hidden: false,
      screens: [],
    });
  },

  WIDGET_SET_TO_HIDE: (state, action) => {
    return updateSettings(state, action.payload, {
      hidden: true,
    });
  },

  WIDGET_SET_TO_SHOW: (state, action) => {
    return updateSettings(state, action.payload, {
      hidden: false,
    });
  },

  WIDGET_SET_TO_BACKGROUND: (state, action) => {
    return updateSettings(state, action.payload, {
      inBackground: true,
    });
  },

  WIDGET_SET_TO_FOREGROUND: (state, action) => {
    return updateSettings(state, action.payload, {
      inBackground: false,
    });
  },

  SCREEN_SELECTED_FOR_WIDGET: (state, action) => {
    const settings = (state.settings && state.settings[action.payload.id]) || {};
    const newScreens = (settings.screens || []).slice();

    if (newScreens.indexOf(action.payload.screenId) === -1) {
      newScreens.push(action.payload.screenId);
    }

    return updateSettings(state, action.payload.id, {
      screens: newScreens,
    });
  },

  SCREEN_DESELECTED_FOR_WIDGET: (state, action) => {
    const settings = (state.settings && state.settings[action.payload.id]) || {};
    const newScreens = (settings.screens || []).filter(
      (s) => s !== action.payload.screenId,
    );

    return updateSettings(state, action.payload.id, {
      screens: newScreens,
    });
  },

  SCREENS_DID_CHANGE: (state, action) => {
    return Object.assign({}, state, {
      screens: action.payload,
    });
  },
};

function updateSettings(state, widgetId, patch) {
  const widgetSettings = state.settings[widgetId];
  const newSettings = Object.assign({}, state.settings, {
    [widgetId]: Object.assign({}, widgetSettings, patch),
  });

  return Object.assign({}, state, {settings: newSettings});
}

module.exports = function reduce(state, action) {
  let newState;
  const handler = handlers[action.type];
  if (handler) {
    newState = handler(state, action);
  } else {
    newState = state;
  }
  return newState;
};

},{}],19:[function(require,module,exports){
'use strict';

function isWidgetPath(filePath) {
  return (
    filePath.indexOf('/node_modules/') === -1 &&
    filePath.indexOf('/src/') === -1 &&
    filePath.indexOf('/lib/') === -1 &&
    /\.coffee$|\.js$|\.jsx$/.test(filePath)
  );
}

function widgetId(filePath, rootPath) {
  const fileParts = filePath
    .replace(rootPath, '')
    .split(/\/+/)
    .filter((part) => !!part);

  return fileParts.join('-')
    .replace(/\./g, '-')
    .replace(/\s/g, '_');
}

module.exports = function resolveWidget(fileEvent) {
  if (!isWidgetPath(fileEvent.filePath)) {
    return undefined;
  }

  return {
    id: widgetId(fileEvent.filePath, fileEvent.rootPath),
    filePath: fileEvent.filePath,
    type: fileEvent.type,
  };
};

},{}],20:[function(require,module,exports){
'use strict';

const fs = require('fs');
const path = require('path');
const stream = require('stream');

module.exports = (publicDir) => {
  const indexHTML = fs.readFileSync(path.join(publicDir, 'index.html'));
  return function serveClient(req, res, next) {
    const bufferStream = new stream.PassThrough();
    bufferStream.pipe(res);
    bufferStream.end(indexHTML);
  };
};

},{"fs":undefined,"path":undefined,"stream":undefined}],21:[function(require,module,exports){
const fs = require('fs');
const path = require('path');
const urls = require('url');

module.exports = (widgetsDir) => (req, res, next) => {
  const url = urls.parse(req.url);
  if (url.pathname !== '/userMain.css') return next();

  fs.ReadStream(path.join(widgetsDir, 'main.css'))
    .on('error', (err) => {
      if (err.code !== 'ENOENT') throw err;
      res.end('');
    })
    .pipe(res);
};

},{"fs":undefined,"path":undefined,"url":undefined}],22:[function(require,module,exports){
const URL = require('url');
const fs = require('fs');
const SourceMapConsumer = require('source-map').SourceMapConsumer;
const convert = require('convert-source-map');
const {Transform} = require('stream');
const byline = require('byline');
const path = require('path');

// middleware to serve widget bundles
module.exports = (bundler, widgetPath) => (req, res, next) => {
  const url = URL.parse(req.url, true);
  const match = url.pathname.match(/\/widgets\/(.+)$/);
  if (match) {
    const code = bundler.get(match[1]);
    if (!code) {
      res.writeHead(404);
      return res.end();
    }
    return url.search
      ? codeLines(code, widgetPath, url.query, res)
      : res.end(code);
  }

  return next();
};

function asErrorJSON(codeLocation, padding) {
  const lineNum = codeLocation.line;
  let i = 0;
  let lines = [];
  return new Transform({
    transform(line, _, next) {
      if (i >= lineNum - padding && i < lineNum + padding) {
        lines.push({lineNum: i + 1, line: line.toString()});
      }
      i++;
      next();
    },
    flush(done) {
      done(null, JSON.stringify({
        line: codeLocation.line,
        column: codeLocation.column,
        lines: lines,
        path: codeLocation.path,
      }));
    },
  });
}

function codeLines(source, widgetDir, options, res) {
  const padding = 5;
  const lineNum = Number(options.line) || 0;
  const column = Number(options.column) || 0;
  const converter = convert.fromSource(source);

  if (!converter) {
    res.writeHead(404);
    res.end('could not find sourcemap comment');
    return;
  }

  SourceMapConsumer.with(converter.toObject(), null, (smc) => {
    var origpos = smc.originalPositionFor({ line: lineNum, column: column });
    if (!origpos.source) {
      res.writeHead(404);
      res.end('no match found for line ' + lineNum + ':' + column + '\n');
      return;
    }

    origpos.path = path.relative(widgetDir, origpos.source);
    byline(fs.createReadStream(origpos.source), {keepEmptyLines: true})
      .pipe(asErrorJSON(origpos, padding))
      .pipe(res)
      .on('error', err => {
        res.writeHead(500);
        res.end(err.message);
      });
  });
}

},{"byline":undefined,"convert-source-map":undefined,"fs":undefined,"path":undefined,"source-map":undefined,"stream":undefined,"url":undefined}],23:[function(require,module,exports){
var through = require('through2');
var path = require('path');
var fs = require('fs');

module.exports = watchify;
module.exports.args = {
    cache: {}, packageCache: {}
};

function watchify (b, opts) {
    if (!opts) opts = {};
    var cache = b._options.cache;
    var pkgcache = b._options.packageCache;
    var delay = typeof opts.delay === 'number' ? opts.delay : 0;
    var changingDeps = {};
    var pending = false;
    var updating = false;
    var mtimes = {};

    var wopts = {persistent: true};
    if (opts.ignoreWatch) {
        wopts.ignored = opts.ignoreWatch !== true
            ? opts.ignoreWatch
            : '**/node_modules/**';
    }
    if (opts.poll || typeof opts.poll === 'number') {
        wopts.usePolling = true;
        wopts.interval = opts.poll !== true
            ? opts.poll
            : undefined;
    }

    if (cache) {
        b.on('reset', collect);
        collect();
    }

    function collect () {
        b.pipeline.get('deps').push(through.obj(function(row, enc, next) {
            var file = row.expose ? b._expose[row.id] : row.file;
            cache[file] = {
                source: row.source,
                deps: Object.assign({}, row.deps)
            };
            this.push(row);
            next();
        }));
    }

    b.on('file', function (file) {
        watchFile(file);
    });

    b.on('package', function (pkg) {
        var file = path.join(pkg.__dirname, 'package.json');
        if (fs.existsSync(file)) {
          watchFile(file);
        }
        if (pkgcache) pkgcache[file] = pkg;
    });

    b.on('reset', reset);
    reset();

    function reset () {
        var time = null;
        var bytes = 0;
        b.pipeline.get('record').on('end', function () {
            time = Date.now();
        });

        b.pipeline.get('wrap').push(through(write, end));
        function write (buf, enc, next) {
            bytes += buf.length;
            this.push(buf);
            next();
        }
        function end () {
            var delta = Date.now() - time;
            b.emit('time', delta);
            b.emit('bytes', bytes);
            b.emit('log', bytes + ' bytes written ('
                + (delta / 1000).toFixed(2) + ' seconds)'
            );
            this.push(null);
        }
    }

    var fwatchers = {};
    var fwatcherFiles = {};
    var ignoredFiles = {};

    b.on('transform', function (tr, mfile) {
        tr.on('file', function (dep) {
            watchFile(mfile, dep);
        });
    });
    b.on('bundle', function (bundle) {
        updating = true;
        bundle.on('error', onend);
        bundle.on('end', onend);
        function onend () { updating = false }
    });

    function watchFile (file, dep) {
        dep = dep || file;
        if (!fwatchers[file]) fwatchers[file] = [];
        if (!fwatcherFiles[file]) fwatcherFiles[file] = [];
        if (fwatcherFiles[file].indexOf(dep) >= 0) return;

        var w = b._watcher(dep, wopts);
        w.setMaxListeners(0);
        w.on('error', b.emit.bind(b, 'error'));
        w.on('change', function () {
            invalidate(file);
        });
        fwatchers[file].push(w);
        fwatcherFiles[file].push(dep);
    }

    function getMTime(filePath) {
        var mtime;

        try {
            fs.statSync(filePath).mtime.getTime();
        } catch (e) {
            if (e.code === 'ENOENT') {
                mtime = new Date().getTime();
            } else {
                throw(e);
            }
        }

        return mtime;
    }

    function invalidate (id) {
        var mtime = getMTime(id);
        if ((mtimes[id] || 0) >= mtime) return;
        mtimes[id] = mtime;

        if (cache) delete cache[id];
        if (pkgcache) delete pkgcache[id];
        changingDeps[id] = true;

        if (!updating && fwatchers[id]) {
            fwatchers[id].forEach(function (w) {
                w.close();
            });
            delete fwatchers[id];
            delete fwatcherFiles[id];
        }

        // wait for the disk/editor to quiet down first:
        if (pending) clearTimeout(pending);
        pending = setTimeout(notify, delay);
    }

    function notify () {
        if (updating) {
            pending = setTimeout(notify, delay);
        } else {
            pending = false;
            b.emit('update', Object.keys(changingDeps));
            changingDeps = {};
        }
    }

    b.close = function () {
        Object.keys(fwatchers).forEach(function (id) {
            fwatchers[id].forEach(function (w) { w.close() });
        });
    };

    b._watcher = function (file, opts) {
        return fs.watch(file, opts);
    };

    return b;
}

},{"fs":undefined,"path":undefined,"through2":undefined}],24:[function(require,module,exports){
var through = require('through2');
var esprima = require('esprima');
var escodegen = require('escodegen');
var stylus = require('stylus');
var nib = require('nib');
var ms = require('ms');

function addExports(node) {
  var widgetObjectExp = node.expression;

  node.expression = {
    type: 'AssignmentExpression',
    operator: '=',
    left: { type: 'Identifier', name: 'module.exports' },
    right: widgetObjectExp,
  };
}

function addId(widgetObjectExp, widetId) {
  var idProperty = {
    type: 'Property',
    key: { type: 'Identifier', name: 'id' },
    value: { type: 'Literal', value: widetId },
    computed: false,
  };

  widgetObjectExp.properties.push(idProperty);
}

function flattenStyle(styleProp, tree) {
  var preface = {
    type: 'Program',
    body: tree.body.slice(0, -1),
  };

  preface.body.push({
    type: 'ExpressionStatement',
    expression: styleProp.value,
  });

  return eval(escodegen.generate(preface));
}

function parseStyle(styleProp, widetId, tree) {
  var styleString;

  if (styleProp.value.type === 'Literal') {
    styleString = styleProp.value.value;
  } else {
    styleString = flattenStyle(styleProp, tree);
  }

  if (typeof styleString !== 'string') {
    return;
  }

  var scopedStyle = '#' + widetId
    + '\n  '
    + styleString.replace(/\n/g, '\n  ');

  var css = stylus(scopedStyle)
    .import('nib')
    .use(nib())
    .render();

  styleProp.key.name = 'css';
  styleProp.value.type = 'Literal';
  styleProp.value.value = css;
}

function parseRefreshFrequency(prop) {
  if (typeof prop.value.value === 'string') {
    prop.value.value = ms(prop.value.value);
  }
}

function parseWidgetProperty(prop, widgetId, tree) {
  switch (prop.key.name) {
    case 'style': parseStyle(prop, widgetId, tree); break;
    case 'refreshFrequency': parseRefreshFrequency(prop); break;
  }
}

function modifyAST(tree, widgetId) {
  var widgetObjectExp = getWidgetObjectExpression(tree);

  if (widgetObjectExp) {
    widgetObjectExp.properties.map(function(prop) {
      parseWidgetProperty(prop, widgetId, tree);
    });
    addId(widgetObjectExp, widgetId);
    addExports(tree.body[tree.body.length - 1]);
  }

  return tree;
}

function getWidgetObjectExpression(tree) {
  var lastStatement = tree.body[tree.body.length - 1];

  if (lastStatement && lastStatement.type === 'ExpressionStatement' ) {
    var widgetObjectExp = lastStatement.expression;
    if (widgetObjectExp.type === 'ObjectExpression') {
      return widgetObjectExp;
    }
  }

  return undefined;
}

module.exports = function(file, options) {
  var widgetId = options.id;
  var src = '';

  function write(buf, enc, next) { src += buf; next(); }
  function end(next) {
    var tree;
    try {
      tree = esprima.parse(src);
      if (tree) {
        this.push(escodegen.generate(modifyAST(tree, widgetId)));
      }
    } catch (e) {
      this.emit('error', e);
    }

    next();
  }

  return through(write, end);
};


},{"escodegen":undefined,"esprima":undefined,"ms":undefined,"nib":undefined,"stylus":undefined,"through2":undefined}]},{},[1]);
