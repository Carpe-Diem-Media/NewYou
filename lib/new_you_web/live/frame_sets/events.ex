defmodule NewYouWeb.FrameSets.Events do
  @moduledoc false

  def frames do
    [
      {:partner_strip, "Community partners", "Trust", "hills",
       [
         {:title, "Heading", "h2", "Together for everyday wellness"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Meet the organisations behind our community workshops."}
       ]},
      {:trust_stats, "Community in numbers", "Trust", "meadow",
       [
         {:title, "Heading", "h2", "Wellness in numbers"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "A snapshot of our programmes and community."}
       ]},
      {:testimonial_carousel, "Portrait testimonials", "Trust", "1494790108377",
       [
         {:title, "Heading", "h2", "What changed in my week"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Two members share how they found time for themselves."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1517841905240"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"}
       ]},
      {:video_testimonials, "Video testimonials", "Trust", "forest",
       [
         {:title, "Heading", "h2", "Stories in motion"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Hear how two members adjusted their routines."}
       ]},
      {:member_story, "Member story", "Trust", "1494790108377",
       [
         {:title, "Heading", "h2", "Meet Naledi"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "What happened when Naledi gave herself a quiet half-hour after work?"},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1517841905240"}
       ]},
      {:ratings_reviews, "Ratings and reviews", "Trust", "meadow",
       [
         {:title, "Heading", "h2", "What members say"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Feedback on the four-week programme."}
       ]},
      {:event_cards, "Event cards", "Community", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "Upcoming wellness events"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Join a workshop, bring a question or listen in from home."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "pause"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "conversation"},
         {:image_3, "Photo 3", "[data-photo=\"3\"]", "kitchen"}
       ]},
      {:event_list, "Dated event list", "Community", "hills",
       [
         {:title, "Heading", "h2", "Upcoming gatherings"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Choose a session that fits your week. All times are South African."}
       ]},
      {:event_detail, "Event detail and signup", "Community", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "How do you recharge?"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Why does an evening with friends energise some of us and wear others out?"},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "community"}
       ]},
      {:speaker_carousel, "Speaker carousel", "Community", "1500648767791",
       [
         {:title, "Heading", "h2", "Meet the hosts"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Get to know the people leading the conversation."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
         {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"}
       ]},
      {:event_experience, "Live and replay event", "Community", "forest",
       [
         {:title, "Heading", "h2", "Watch together, or later"},
         {:body, "Introduction", ".site-heading > p:last-child",
          "Catch up on a session you missed."}
       ]}
    ]
  end
end
