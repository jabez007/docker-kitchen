# Automatically attach to or create a tmux session
if type -q tmux # check whether tmux is installed on our system
    # Check if we're already inside a tmux session
    if not set -q TMUX
        if tmux has-session -t default 2>/dev/null
            tmux attach-session -t default
        else
            tmux new-session -s default
        end
    end
end
