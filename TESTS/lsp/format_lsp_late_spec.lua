--- The `format_lsp` key: an answer of the server must never be applied over text
--- typed after the request. The server here is in-process and answers late; no
--- program is started.

describe("lsp.bindings.actions.format_lsp", function()
  local api = vim.api
  local buf, client_id

  --- A server whose formatting puts `;` behind the first line, 50 ms late.
  local function late_server()
    local closing = false
    return function(_dispatchers)
      return {
        request = function(method, _params, callback)
          local result = nil
          local delay = 0
          if method == "initialize" then
            result = { capabilities = { documentFormattingProvider = true } }
          elseif method == "textDocument/formatting" then
            delay = 50
            result = {
              {
                range = {
                  start = { line = 0, character = 5 },
                  ["end"] = { line = 0, character = 5 },
                },
                newText = ";",
              },
            }
          end
          vim.defer_fn(function()
            callback(nil, result)
          end, delay)
          return true, 1
        end,
        notify = function()
          return true
        end,
        is_closing = function()
          return closing
        end,
        terminate = function()
          closing = true
        end,
      }
    end
  end

  before_each(function()
    buf = api.nvim_create_buf(true, true)
    api.nvim_win_set_buf(0, buf)
    api.nvim_buf_set_lines(buf, 0, -1, false, { "a = 1" })
    client_id = vim.lsp.start({ name = "late_format", cmd = late_server() }, { bufnr = buf })
    vim.wait(1000, function()
      return #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/formatting" }) > 0
    end, 10)
  end)

  after_each(function()
    local client = vim.lsp.get_client_by_id(client_id)
    if client then
      client:stop(true)
    end
    pcall(api.nvim_buf_delete, buf, { force = true })
  end)

  it("keeps what is typed after the key", function()
    require("lsp.bindings.actions").format_lsp()
    api.nvim_buf_set_text(buf, 0, 0, 0, 0, { "local " })
    vim.wait(200, function()
      return false
    end, 20)
    assert.are.same({ "local a = 1;" }, api.nvim_buf_get_lines(buf, 0, -1, false))
  end)
end)
