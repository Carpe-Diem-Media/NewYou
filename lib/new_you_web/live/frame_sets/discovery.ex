defmodule NewYouWeb.FrameSets.Discovery do
  def frames do
    [
      {:archive, "Editorial archive", "Discovery", "forest",
       [
         {:title, "Heading", "h2", "Ideas for the way you move"},
         {:body, "Introduction", ".discovery-intro",
          "Stories, practical advice and small steps for feeling good outdoors."},
         {:image_1, "Featured image", ".discovery-feature img", "forest"}
       ]},
      {:magazine, "Magazine stories", "Discovery", "ridge",
       [
         {:title, "Heading", "h2", "The weekend edition"},
         {:body, "Introduction", ".discovery-intro", "A little inspiration for your next walk."},
         {:image_1, "Lead image", ".discovery-feature img", "ridge"}
       ]},
      {:category_archive, "Category archive", "Discovery", "hills",
       [
         {:title, "Heading", "h2", "Walking together"},
         {:body, "Introduction", ".discovery-intro",
          "Stories and tips for finding your stride with others."},
         {:image_1, "Lead image", ".discovery-feature img", "hills"}
       ]},
      {:search_results, "Search and filter", "Discovery", "trees",
       [
         {:title, "Heading", "h2", "Find something useful"},
         {:body, "Introduction", ".discovery-intro",
          "Search the library or narrow your results by topic."}
       ]},
      {:resources, "Resource library", "Discovery", "woodland",
       [
         {:title, "Heading", "h2", "Your resource library"},
         {:body, "Introduction", ".discovery-intro",
          "Practical guides and ideas to take with you."}
       ]},
      {:content_carousel, "Story carousel", "Discovery", "meadow",
       [
         {:title, "Heading", "h2", "A little more inspiration"},
         {:body, "Introduction", ".discovery-intro", "Make space for something good this week."},
         {:image_1, "First image", ".discovery-carousel img", "meadow"}
       ]},
      {:related_content, "Related stories", "Discovery", "lake",
       [
         {:title, "Heading", "h2", "Keep reading"},
         {:body, "Introduction", ".discovery-intro", "More ideas for your next outing."},
         {:image_1, "First image", ".discovery-cards img", "lake"}
       ]},
      {:author_profile, "Author profile", "Discovery", "1494790108377",
       [
         {:title, "Name", "h2", "Mia Jacobs"},
         {:body, "Biography", ".discovery-intro",
          "Mia is a walking enthusiast and community guide who believes a good conversation makes every step better."},
         {:image_1, "Portrait", "img", "1494790108377"}
       ]}
    ]
  end
end
