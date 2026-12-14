defmodule NewYouWeb.FrameSets.Navigation do
  @moduledoc false
  def frames do
    [
      {:header_alpha, "Public header", "Navigation", "ridge", []},
      {:header_bravo, "Photo overlay header", "Navigation", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "What helps you feel like yourself?"},
         {:action, "Link text", ".site-nav-hero__copy a span:first-child",
          "Explore the programme"},
         {:image_1, "Background photo", "[data-photo=\"1\"]", "wellness-breakfast"}
       ]},
      {:header_charlie, "Editorial header", "Navigation", "ridge", []},
      {:header_delta, "Participant header", "Navigation", "ridge", []},
      {:mobile_dock, "Mobile quick navigation", "Navigation", "ridge", []},
      {:announcement, "Announcement bar", "Navigation", "ridge",
       [
         {:title, "Message", "p", "New programme · Your wellness rhythm"},
         {:action, "Link text", "a span:first-child", "Explore four weeks"}
       ]},
      {:breadcrumbs, "Breadcrumbs", "Navigation", "ridge",
       [
         {:title, "Current page", "[aria-current]",
          "How your temperament shapes the way you rest"}
       ]},
      {:sticky_subnav, "Sticky section navigation", "Navigation", "ridge",
       [
         {:title, "Programme name", "strong", "Your wellness rhythm"},
         {:action, "Link text", ".site-nav__cta", "Join the programme"}
       ]},
      {:minimal_footer, "Minimal footer", "Navigation", "ridge",
       [{:title, "Message", "p", "A little better, together."}]},
      {:expanded_footer, "Expanded footer", "Navigation", "ridge",
       [
         {:title, "Heading", "h2", "A little better, together."},
         {:body, "Introduction", ".site-footer__intro p",
          "Make space for the things that make you feel more like you."},
         {:action, "Link text", ".site-footer__button span:first-child", "Join NewYou"}
       ]}
    ]
  end
end
