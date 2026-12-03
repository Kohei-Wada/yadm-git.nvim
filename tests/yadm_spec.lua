local yadm = require "yadm-git.yadm"
local stub = require "luassert.stub"

describe("yadm-git.yadm", function()
  local orig_vim_fn
  local orig_vim_env
  local orig_vim_uv
  local logger

  before_each(function()
    orig_vim_fn = vim.fn
    orig_vim_env = vim.env
    orig_vim_uv = vim.uv
    require("yadm-git.options").setup {}
    yadm._tracked = nil
    logger = require "yadm-git.logger"
    stub(logger, "warn")
    stub(logger, "info")
    stub(logger, "debug")

    -- Set up mock environment
    vim.env = {
      HOME = "/home/testuser",
      XDG_DATA_HOME = nil, -- Use default
    }

    -- Mock vim.fn functions
    vim.fn = {
      finddir = stub(vim.fn, "finddir"),
      findfile = stub(vim.fn, "findfile"),
      isdirectory = stub(vim.fn, "isdirectory"),
      getcwd = stub(vim.fn, "getcwd"),
      fnamemodify = stub(vim.fn, "fnamemodify"),
      expand = stub(vim.fn, "expand"),
    }
    -- Mock vim.fn.expand (defaults to same as HOME)
    vim.fn.expand.returns "/home/testuser"
  end)

  after_each(function()
    vim.fn = orig_vim_fn
    vim.env = orig_vim_env
    vim.uv = orig_vim_uv
    logger.warn:revert()
    logger.info:revert()
    logger.debug:revert()
  end)

  describe("is_yadm_managed", function()
    it("returns true when not in git but has yadm repo and under HOME", function()
      -- No .git directory or file
      vim.fn.getcwd.returns "/home/testuser/.config/nvim"
      vim.fn.finddir.on_call_with(".git", "/home/testuser/.config/nvim;").returns ""
      vim.fn.findfile.on_call_with(".git", "/home/testuser/.config/nvim;").returns ""
      -- Has yadm repo
      vim.fn.isdirectory.on_call_with("/home/testuser/.local/share/yadm/repo.git").returns(1)
      -- Under HOME
      vim.fn.fnamemodify.returns "/home/testuser/.config/nvim/"

      assert.is_true(yadm.is_yadm_managed())
    end)

    it("returns false when in git repository", function()
      -- Has .git directory
      vim.fn.getcwd.returns "/some/project"
      vim.fn.finddir.on_call_with(".git", "/some/project;").returns "/some/project/.git"

      assert.is_false(yadm.is_yadm_managed())
    end)

    it("returns false when in git worktree", function()
      -- No .git directory but has .git file (worktree)
      vim.fn.getcwd.returns "/some/worktree"
      vim.fn.finddir.on_call_with(".git", "/some/worktree;").returns ""
      vim.fn.findfile.on_call_with(".git", "/some/worktree;").returns "/some/worktree/.git"

      assert.is_false(yadm.is_yadm_managed())
    end)

    it("returns false when no yadm repo exists", function()
      -- No .git directory or file
      vim.fn.getcwd.returns "/home/testuser/.config"
      vim.fn.finddir.on_call_with(".git", "/home/testuser/.config;").returns ""
      vim.fn.findfile.on_call_with(".git", "/home/testuser/.config;").returns ""
      -- No yadm repo
      vim.fn.isdirectory.returns(0)

      assert.is_false(yadm.is_yadm_managed())
    end)

    it("returns false when not under HOME", function()
      -- No .git directory or file
      vim.fn.getcwd.returns "/tmp/test"
      vim.fn.finddir.on_call_with(".git", "/tmp/test;").returns ""
      vim.fn.findfile.on_call_with(".git", "/tmp/test;").returns ""
      -- Has yadm repo
      vim.fn.isdirectory.on_call_with("/home/testuser/.local/share/yadm/repo.git").returns(1)
      -- Not under HOME
      vim.fn.fnamemodify.returns "/tmp/test/"

      assert.is_false(yadm.is_yadm_managed())
    end)

    -- Regression: immutable distros (Bazzite, etc.) where $HOME points to the
    -- symlinked path (/home/user) but `vim.fn.fnamemodify()` and `vim.fn.getcwd()`
    -- resolve symlinks and thus return /var/home/user.
    -- `vim.fn.expand("~")` also resolves symlinks, so use that as the source of truth.
    it("returns true on immutable distros where /home/ is a symlink to /var/home/", function()
      vim.env.HOME = "/home/testuser"

      vim.fn.expand.returns "/var/home/testuser"
      vim.fn.getcwd.returns "/var/home/testuser/.config/nvim"
      vim.fn.finddir.on_call_with(".git", "/var/home/testuser/.config/nvim;").returns ""
      vim.fn.findfile.on_call_with(".git", "/var/home/testuser/.config/nvim;").returns ""
      vim.fn.isdirectory.on_call_with("/var/home/testuser/.local/share/yadm/repo.git").returns(1)
      vim.fn.fnamemodify.returns "/var/home/testuser/.config/nvim/"

      assert.is_true(yadm.is_yadm_managed())
    end)
  end)

  describe("is_yadm_managed with tracked_only", function()
    local system_calls
    local index_mtime
    local orig_vim_system = vim.system

    local function in_home_dir(cwd)
      vim.fn.getcwd.returns(cwd)
      vim.fn.finddir.returns ""
      vim.fn.findfile.returns ""
      vim.fn.isdirectory.on_call_with("/home/testuser/.local/share/yadm/repo.git").returns(1)
      vim.fn.fnamemodify.returns(cwd .. "/")
    end

    before_each(function()
      require("yadm-git.options").setup { tracked_only = true }
      system_calls = 0
      index_mtime = { sec = 1, nsec = 0 }
      vim.uv = {
        fs_stat = function(path)
          assert.equals("/home/testuser/.local/share/yadm/repo.git/index", path)
          return { mtime = index_mtime }
        end,
      }
      vim.system = function(cmd, opts)
        system_calls = system_calls + 1
        assert.equals("/home/testuser", opts.cwd)
        return {
          wait = function()
            return { code = 0, stdout = ".zshrc\0.config/nvim/init.lua\0.config/nvim/lua/plugins.lua\0" }
          end,
        }
      end
    end)

    after_each(function()
      vim.system = orig_vim_system
    end)

    it("returns true in a directory containing a tracked file", function()
      in_home_dir "/home/testuser/.config/nvim"
      assert.is_true(yadm.is_yadm_managed())
    end)

    it("returns true in an ancestor of a tracked file", function()
      in_home_dir "/home/testuser/.config"
      assert.is_true(yadm.is_yadm_managed())
    end)

    it("returns true in HOME itself", function()
      in_home_dir "/home/testuser"
      assert.is_true(yadm.is_yadm_managed())
    end)

    it("returns false in a directory without tracked files", function()
      in_home_dir "/home/testuser/Pictures"
      assert.is_false(yadm.is_yadm_managed())
    end)

    it("does not match a sibling that shares a prefix", function()
      in_home_dir "/home/testuser/.config/nvim-old"
      assert.is_false(yadm.is_yadm_managed())
    end)

    it("runs git only when the index changes", function()
      in_home_dir "/home/testuser/.config/nvim"
      yadm.is_yadm_managed()
      yadm.is_yadm_managed()
      assert.equals(1, system_calls)

      index_mtime = { sec = 2, nsec = 0 }
      yadm.is_yadm_managed()
      assert.equals(2, system_calls)
    end)

    it("returns false when git ls-files fails", function()
      vim.system = function()
        return {
          wait = function()
            return { code = 128, stdout = "", stderr = "fatal" }
          end,
        }
      end
      in_home_dir "/home/testuser/.config/nvim"
      assert.is_false(yadm.is_yadm_managed())
    end)
  end)

  describe("setup_yadm_env", function()
    it("sets GIT_DIR and GIT_WORK_TREE when modern yadm repo exists", function()
      vim.fn.isdirectory.on_call_with("/home/testuser/.local/share/yadm/repo.git").returns(1)

      yadm.setup_yadm_env()

      assert.equals("/home/testuser/.local/share/yadm/repo.git", vim.env.GIT_DIR)
      assert.equals("/home/testuser", vim.env.GIT_WORK_TREE)
    end)

    it("sets GIT_DIR and GIT_WORK_TREE when legacy yadm repo exists", function()
      vim.fn.isdirectory.on_call_with("/home/testuser/.local/share/yadm/repo.git").returns(0)
      vim.fn.isdirectory.on_call_with("/home/testuser/.yadm/repo.git").returns(1)

      yadm.setup_yadm_env()

      assert.equals("/home/testuser/.yadm/repo.git", vim.env.GIT_DIR)
      assert.equals("/home/testuser", vim.env.GIT_WORK_TREE)
    end)

    it("respects XDG_DATA_HOME when set", function()
      vim.env.XDG_DATA_HOME = "/custom/data"
      vim.fn.isdirectory.on_call_with("/custom/data/yadm/repo.git").returns(1)

      yadm.setup_yadm_env()

      assert.equals("/custom/data/yadm/repo.git", vim.env.GIT_DIR)
      assert.equals("/home/testuser", vim.env.GIT_WORK_TREE)
    end)

    it("warns if no yadm repo found", function()
      vim.fn.isdirectory.returns(0)

      yadm.setup_yadm_env()

      assert.stub(logger.warn).was_called_with "Could not find yadm repository"
      assert.is_nil(vim.env.GIT_DIR)
      assert.is_nil(vim.env.GIT_WORK_TREE)
    end)

    -- Regression: on immutable distros, GIT_WORK_TREE must follow symlinks
    -- rather than just using $HOME, matching how Neovim resolves paths.
    it("sets GIT_WORK_TREE from vim.fn.expand, not $HOME, when they disagree", function()
      vim.env.HOME = "/home/testuser"
      vim.fn.expand.returns "/var/home/testuser"

      vim.fn.isdirectory.on_call_with("/var/home/testuser/.local/share/yadm/repo.git").returns(1)

      yadm.setup_yadm_env()

      assert.equals("/var/home/testuser/.local/share/yadm/repo.git", vim.env.GIT_DIR)
      assert.equals("/var/home/testuser", vim.env.GIT_WORK_TREE)
    end)
  end)

  describe("clear_yadm_env", function()
    it("clears GIT_DIR and GIT_WORK_TREE environment variables", function()
      -- Set up environment variables first
      vim.env.GIT_DIR = "/home/testuser/.local/share/yadm/repo.git"
      vim.env.GIT_WORK_TREE = "/home/testuser"

      yadm.clear_yadm_env()

      assert.is_nil(vim.env.GIT_DIR)
      assert.is_nil(vim.env.GIT_WORK_TREE)
    end)

    it("logs info message when clearing environment", function()
      vim.env.GIT_DIR = "/some/path"
      vim.env.GIT_WORK_TREE = "/some/other/path"

      yadm.clear_yadm_env()

      assert.stub(logger.info).was_called_with "Cleared yadm environment variables"
    end)

    it("works correctly even when environment variables are already nil", function()
      vim.env.GIT_DIR = nil
      vim.env.GIT_WORK_TREE = nil

      -- Should not error
      yadm.clear_yadm_env()

      assert.is_nil(vim.env.GIT_DIR)
      assert.is_nil(vim.env.GIT_WORK_TREE)
      assert.stub(logger.info).was_called_with "Cleared yadm environment variables"
    end)
  end)
end)
