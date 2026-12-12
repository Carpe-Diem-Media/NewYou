defmodule NewYouWeb.FrameSets.Navigation do
  @moduledoc false
  def frames do
    [
      {:header_alpha, "Public header", "Navigation", "ridge", []},
      {:header_bravo, "Photo overlay header", "Navigation", "hikers",
       [
         {:title, "Heading", "h2", "A little more room to feel good."},
         {:action, "Link text", ".ny-nav-hero__copy a span:first-child", "Explore the programme"},
         {:image_1, "Background photo", "[data-photo=\"1\"]", "hikers"}
       ]},
      {:header_charlie, "Editorial header", "Navigation", "ridge", []},
      {:header_delta, "Participant header", "Navigation", "ridge", []},
      {:mobile_dock, "Mobile quick navigation", "Navigation", "ridge", []},
      {:announcement, "Announcement bar", "Navigation", "ridge",
       [
         {:title, "Message", "p", "A little time for you. Meet Walk Your Way."},
         {:action, "Link text", "a span:first-child", "Take a look"}
       ]},
      {:breadcrumbs, "Breadcrumbs", "Navigation", "ridge",
       [{:title, "Current page", "[aria-current]", "Your first walk around the lake"}]},
      {:sticky_subnav, "Sticky section navigation", "Navigation", "ridge",
       [
         {:title, "Programme name", "strong", "Walk Your Way"},
         {:action, "Link text", ".ny-nav__cta", "Join the programme"}
       ]},
      {:minimal_footer, "Minimal footer", "Navigation", "ridge",
       [{:title, "Message", "p", "A little better, together."}]},
      {:expanded_footer, "Expanded footer", "Navigation", "ridge",
       [
         {:title, "Heading", "h2", "A little better, together."},
         {:body, "Introduction", ".ny-footer__intro p",
          "Make space for the things that make you feel more like you."},
         {:action, "Link text", ".ny-footer__button span:first-child", "Join NewYou"}
       ]}
    ]
  end
end
