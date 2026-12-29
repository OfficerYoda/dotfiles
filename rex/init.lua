-- tmux (~/.config/tmux/tmux.conf), prefix ctrl+;
rex.bind("ctrl+;>ctrl+;", "pane.send_key", { key = "ctrl+;" })
rex.bind("ctrl+;>r", "client.config.reload")
rex.bind("ctrl+;>x", "pane.close")
