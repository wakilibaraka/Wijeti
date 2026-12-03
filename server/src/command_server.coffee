# middleware to serve the results of shell commands
# Listens to POST /run/
{spawn} = require('child_process')
tokensMatch = require('./authToken')

module.exports = (workingDir, useLoginShell, authToken) ->
  args = if useLoginShell then ['-l'] else []
  # the Connect middleware
  (req, res, next) ->
    return next() unless req.method == 'POST' and req.url == '/run/'
    if authToken and not tokensMatch(authToken, req.headers['x-wijeti-token'])
      res.writeHead 403
      res.end 'forbidden'
      return

    shell = spawn 'bash', args, cwd: workingDir
    closed = false

    setStatusOnce = (status) ->
      return if closed or res.writableEnded
      res.writeHead status
      setStatusOnce = ->

    shell.stdin.on 'error', ->

    shell.stderr.on 'data', (d) ->
      setStatusOnce 500
      res.write d unless closed or res.writableEnded

    shell.stdout.on 'data', (d) ->
      setStatusOnce 200
      res.write d unless closed or res.writableEnded

    shell.on 'error', (err) ->
      setStatusOnce 500
      res.write err.message unless closed or res.writableEnded
      res.end() unless closed or res.writableEnded

    shell.on 'close', ->
      setStatusOnce 200
      res.end() unless closed or res.writableEnded

    res.on 'close', ->
      closed = true
      shell.kill('SIGTERM') unless res.writableEnded

    req.on 'data', (chunk) ->
      shell.stdin.write chunk if shell.stdin.writable

    req.on 'end', ->
      if shell.stdin.writable
        shell.stdin.write '\n'
        shell.stdin.end()





