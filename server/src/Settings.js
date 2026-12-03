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
