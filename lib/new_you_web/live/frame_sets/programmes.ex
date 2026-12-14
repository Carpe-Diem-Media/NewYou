defmodule NewYouWeb.FrameSets.Programmes do
  @moduledoc false
  def frames do
    [
      {:programme_cards, "Programme cards", "Programmes", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Learn at your own pace or join us live"},
         {:intro, "Introduction", ".site-heading > p:last-child",
          "Choose a four-week programme or start with a single conversation."},
         {:first, "First title", ".pg-card:first-child h3", "Your wellness rhythm"},
         {:body, "First description", ".pg-card:first-child p",
          "Four weeks to explore temperament, energy, eating, rest and movement."},
         {:second, "Second title", ".pg-card:last-child h3", "How do you recharge?"},
         {:second_body, "Second description", ".pg-card:last-child p",
          "Join a webinar about temperament and rest."},
         {:image_1, "First photo", ".pg-card:first-child img", "journal"},
         {:image_2, "Second photo", ".pg-card:last-child img", "friends"}
       ]},
      {:programme_hero, "Programme hero", "Programmes", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "Your wellness rhythm"},
         {:body, "Introduction", ".pg-hero__copy > p:nth-of-type(2)",
          "Get to know your temperament, notice your energy patterns and plan meals, movement and rest around your week."},
         {:image_1, "Photo", "img", "conversation"}
       ]},
      {:programme_overview, "Programme overview", "Programmes", "trees",
       [
         {:title, "Heading", "h2", "A closer look at your everyday wellness"},
         {:body, "Introduction", ".pg-overview > div:first-child > p:nth-of-type(2)",
          "Explore your energy, eating, rest and movement over four weeks."},
         {:audience, "Intended audience", ".pg-overview__details p",
          "For anyone curious about their temperament and everyday wellness."}
       ]},
      {:curriculum, "Programme curriculum", "Programmes", "forest",
       [
         {:title, "Heading", "h2", "Your four-week programme"},
         {:intro, "Introduction", ".pg-curriculum > div:first-child > p:last-child",
          "Open each week to see what is ahead."},
         {:week1, "Week one", "details:nth-child(1) strong", "Getting to know your temperament"},
         {:body1, "Week one description", "details:nth-child(1) p",
          "Explore your temperament and reflect on your daily patterns."},
         {:week2, "Week two", "details:nth-child(2) strong", "What gives you energy?"},
         {:body2, "Week two description", "details:nth-child(2) p",
          "Notice the people, activities and routines that affect your energy."},
         {:week3, "Week three", "details:nth-child(3) strong", "Eating and rest"},
         {:body3, "Week three description", "details:nth-child(3) p",
          "Consider how meals and rest fit into your day."},
         {:week4, "Week four", "details:nth-child(4) strong", "Movement and your routine"},
         {:body4, "Week four description", "details:nth-child(4) p",
          "Explore movement you enjoy and choose habits to carry forward."}
       ]},
      {:programme_schedule, "Programme schedule", "Programmes", "ridge",
       [
         {:title, "Heading", "h2", "Your week, your way"},
         {:intro, "Introduction", ".site-heading > p:last-child",
          "A few ideas for making time for your wellness during the week."},
         {:first, "First session", ".pg-schedule article:nth-child(1) h3", "Check in"},
         {:second, "Second session", ".pg-schedule article:nth-child(2) h3",
          "Explore your energy"},
         {:third, "Third session", ".pg-schedule article:nth-child(3) h3", "Make time to rest"}
       ]},
      {:programme_comparison, "Programme comparison", "Programmes", "meadow",
       [
         {:title, "Heading", "h2", "Choose what to explore"},
         {:intro, "Introduction", ".site-heading > p:last-child",
          "Follow the programme at your own pace or join a webinar."}
       ]},
      {:expert_intro, "Expert introduction", "Programmes", "1524504388940",
       [
         {:title, "Heading", "h2", "Meet Mia Jacobs"},
         {:body, "Introduction", ".pg-expert div > p:last-of-type",
          "Mia leads each weekly lesson. She’ll help you notice your patterns and choose one change to try at home."},
         {:image_1, "Portrait", "img", "1494790108377"}
       ]},
      {:enrolment_bar, "Enrolment bar", "Programmes", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Your wellness rhythm"},
         {:price, "Price", "p", "R349 once-off"}
       ]},
      {:product_detail, "Product detail", "Programmes", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Your wellness rhythm"},
         {:body, "Introduction", ".pg-product__copy > p:nth-of-type(2)",
          "A self-guided four-week programme about temperament and everyday wellness."},
         {:price, "Price", ".pg-price", "R349"},
         {:image_1, "First photo", ".pg-gallery__photos img:first-child", "pause"},
         {:image_2, "Second photo", ".pg-gallery__photos img:last-child", "kitchen"}
       ]}
    ]
  end
end
