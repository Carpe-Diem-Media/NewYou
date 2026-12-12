defmodule NewYouWeb.FrameSets.Programmes do
  @moduledoc false
  def frames do
    [
      {:programme_cards, "Programme cards", "Programmes", "hills",
       [
         {:title, "Heading", "h2", "Move in a way that feels good"},
         {:intro, "Introduction", ".ny-heading > p:last-child",
          "Choose a little structure or join us outside."},
         {:first, "First title", ".pg-card:first-child h3", "Walk Your Way"},
         {:body, "First description", ".pg-card:first-child p",
          "A four-week programme to build a walking routine at your own pace."},
         {:second, "Second title", ".pg-card:last-child h3", "Saturday walking club"},
         {:second_body, "Second description", ".pg-card:last-child p",
          "Meet the community for a relaxed walk together."},
         {:image_1, "First photo", ".pg-card:first-child img", "hills"},
         {:image_2, "Second photo", ".pg-card:last-child img", "hikers"}
       ]},
      {:programme_hero, "Programme hero", "Programmes", "hikers",
       [
         {:title, "Heading", "h2", "Walk Your Way"},
         {:body, "Introduction", ".pg-hero__copy > p:nth-of-type(2)",
          "Make room for movement with a practical plan that meets you where you are."},
         {:image_1, "Photo", "img", "hikers"}
       ]},
      {:programme_overview, "Programme overview", "Programmes", "trees",
       [
         {:title, "Heading", "h2", "A little time outside, made yours"},
         {:body, "Introduction", ".pg-overview > div:first-child > p:nth-of-type(2)",
          "Build a routine one walk at a time, with a plan you can fit around your life."},
         {:audience, "Intended audience", ".pg-overview__details p",
          "For beginners, returning walkers and anyone looking for a manageable movement routine."}
       ]},
      {:curriculum, "Programme curriculum", "Programmes", "forest",
       [
         {:title, "Heading", "h2", "A plan that moves with you"},
         {:intro, "Introduction", ".pg-curriculum > div:first-child > p:last-child",
          "Open each week to see what is ahead."},
         {:week1, "Week one", "details:nth-child(1) strong", "Find your starting point"},
         {:body1, "Week one description", "details:nth-child(1) p",
          "Start with comfortable walks and notice what works for you."},
         {:week2, "Week two", "details:nth-child(2) strong", "Build a rhythm"},
         {:body2, "Week two description", "details:nth-child(2) p",
          "Make space for regular walks in your week."},
         {:week3, "Week three", "details:nth-child(3) strong", "Go a little further"},
         {:body3, "Week three description", "details:nth-child(3) p",
          "Explore a longer route or add a few minutes at your own pace."},
         {:week4, "Week four", "details:nth-child(4) strong", "Keep going"},
         {:body4, "Week four description", "details:nth-child(4) p",
          "Reflect on your progress and choose what you want to carry forward."}
       ]},
      {:programme_schedule, "Programme schedule", "Programmes", "ridge",
       [
         {:title, "Heading", "h2", "Your week, your way"},
         {:intro, "Introduction", ".ny-heading > p:last-child",
          "Three moments for movement, with plenty of room for life."},
         {:first, "First session", ".pg-schedule article:nth-child(1) h3", "Ease in"},
         {:second, "Second session", ".pg-schedule article:nth-child(2) h3", "Find your rhythm"},
         {:third, "Third session", ".pg-schedule article:nth-child(3) h3",
          "Take the scenic route"}
       ]},
      {:programme_comparison, "Programme comparison", "Programmes", "meadow",
       [
         {:title, "Heading", "h2", "Choose how you move"},
         {:intro, "Introduction", ".ny-heading > p:last-child",
          "Follow a plan on your own, or find company outside."}
       ]},
      {:expert_intro, "Expert introduction", "Programmes", "1524504388940",
       [
         {:title, "Heading", "h2", "Meet Mia Jacobs"},
         {:body, "Introduction", ".pg-expert div > p:last-of-type",
          "Mia is your guide for Walk Your Way. Her approach is simple: start where you are and make movement part of your everyday life."},
         {:image_1, "Portrait", "img", "1524504388940"}
       ]},
      {:enrolment_bar, "Enrolment bar", "Programmes", "hills",
       [
         {:title, "Heading", "h2", "Walk Your Way"},
         {:price, "Price", "p", "R349 once-off"}
       ]},
      {:product_detail, "Product detail", "Programmes", "hills",
       [
         {:title, "Heading", "h2", "Walk Your Way"},
         {:body, "Introduction", ".pg-product__copy > p:nth-of-type(2)",
          "A flexible four-week walking programme for your own pace and your own routine."},
         {:price, "Price", ".pg-price", "R349"},
         {:image_1, "First photo", ".pg-gallery__photos img:first-child", "hills"},
         {:image_2, "Second photo", ".pg-gallery__photos img:last-child", "forest"}
       ]}
    ]
  end
end
