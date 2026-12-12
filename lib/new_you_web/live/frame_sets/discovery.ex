defmodule NewYouWeb.FrameSets.Discovery do
  def frames do
    [
      {:archive, "Editorial archive", "Discovery", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Ideas for everyday wellness"},
         {:body, "Introduction", ".discovery-intro",
          "Stories and practical ideas about temperament, health and daily routines."},
         {:image_1, "Featured image", ".discovery-feature img", "rest"}
       ]},
      {:magazine, "Magazine stories", "Discovery", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "This week’s reading"},
         {:body, "Introduction", ".discovery-intro", "Read about rest, food and movement."},
         {:image_1, "Lead image", ".discovery-feature img", "journal"}
       ]},
      {:category_archive, "Category archive", "Discovery", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Temperament and rest"},
         {:body, "Introduction", ".discovery-intro",
          "Ideas for noticing what helps you rest and recharge."},
         {:image_1, "Lead image", ".discovery-feature img", "pause"}
       ]},
      {:search_results, "Search and filter", "Discovery", "trees",
       [
         {:title, "Heading", "h2", "Explore health and wellness"},
         {:body, "Introduction", ".discovery-intro",
          "Find articles, programmes and practical tools by topic."}
       ]},
      {:resources, "Resource library", "Discovery", "woodland",
       [
         {:title, "Heading", "h2", "Your resource library"},
         {:body, "Introduction", ".discovery-intro",
          "Practical guides and ideas to take with you."}
       ]},
      {:content_carousel, "Story carousel", "Discovery", "meadow",
       [
         {:title, "Heading", "h2", "More from the journal"},
         {:body, "Introduction", ".discovery-intro",
          "Explore practical ideas for everyday wellness."},
         {:image_1, "First image", ".discovery-carousel img", "stretch"}
       ]},
      {:related_content, "Related stories", "Discovery", "lake",
       [
         {:title, "Heading", "h2", "Keep reading"},
         {:body, "Introduction", ".discovery-intro",
          "More stories about temperament and daily routines."},
         {:image_1, "First image", ".discovery-cards img", "friends"}
       ]},
      {:author_profile, "Author profile", "Discovery", "1494790108377",
       [
         {:title, "Name", "h2", "Mia Jacobs"},
         {:body, "Biography", ".discovery-intro",
          "Mia Jacobs is a wellness facilitator who writes about temperament and everyday routines."},
         {:image_1, "Portrait", "img", "1494790108377"}
       ]}
    ]
  end
end
