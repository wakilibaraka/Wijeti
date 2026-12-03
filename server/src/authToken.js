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
