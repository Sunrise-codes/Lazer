local home = {
  id = "home", title = "Listening Desk", fullPage = true,
  elements = {
    {type = "section", id = "heading", title = "Listening Desk"},
    {type = "text", id = "status", text = "Focus mode is off"},
    {type = "button", id = "preferences", title = "Preferences"},
    {type = "button", id = "player", title = "Now playing"}
  },
  body = {
    type = "scroll",
    child = {
      type = "container", padding = 20,
      child = {
        type = "column", crossAxis = "stretch", gap = 12,
        children = {
          {ref = "heading"}, {ref = "status"},
          {type = "wrap", gap = 8, children = {
            {ref = "preferences"}, {ref = "player"}
          }}
        }
      }
    }
  }
}

local preferences = {
  id = "preferences", title = "Listening preferences", fullPage = true,
  elements = {
    {type = "toggle", id = "focus", title = "Focus mode", value = false},
    {type = "button", id = "back", title = "Back to desk"}
  },
  body = {
    type = "container", padding = 20,
    child = {type = "column", crossAxis = "stretch", gap = 8,
      children = {{ref = "focus"}, {ref = "back"}}}
  }
}

return {
  call = function(operation, args)
    if operation == "describe" then
      return {providers = {}, pages = {home, preferences}}
    end
    if operation == "page_event" then
      if args.page == "home" and args.id == "preferences" then
        return host.pages.page_push("self:preferences")
      elseif args.page == "home" and args.id == "player" then
        return host.pages.page_push(host.pages.now_playing)
      elseif args.page == "preferences" and args.id == "focus" then
        host.update_page_element({
          page = "home", id = "status",
          text = args.value and "Focus mode is on" or "Focus mode is off"
        })
      elseif args.page == "preferences" and args.id == "back" then
        return host.pages.page_pop()
      end
    end
    return true
  end
}
