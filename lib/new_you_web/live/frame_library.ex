defmodule NewYouWeb.FrameLibrary do
  @moduledoc """
  Development-only catalogue. Phoenix compiles the same templates the editor
  offers for copying. Only the browser sees edits to the sample values.
  """
  use Phoenix.Component

  import NewYouWeb.Components.Design.Section
  import NewYouWeb.Components.Design.PhotoSections
  import NewYouWeb.Components.Design.Card
  import NewYouWeb.Components.Design.Link
  import NewYouWeb.Components.Design.Icon
  import NewYouWeb.Components.Design.FrameSections

  embed_templates "frames/*.html"

  @photos [
    {"kitchen", "Fresh vegetables and ingredients arranged for cooking"},
    {"sunrise", "A person stretching out their arms in the morning sun"},
    {"pause", "A quiet moment on a mat overlooking the trees"},
    {"rest", "A person resting among flowers"},
    {"friends", "Friends standing together in the evening sun"},
    {"conversation", "Friends chatting in the afternoon light"},
    {"journal", "An open notebook, pen and glasses"},
    {"class", "A group exercising on mats"},
    {"lotus", "A flower in soft light"},
    {"community", "Friends sitting together by the sea"},
    {"stretch", "A person stretching at sunset"},
    {"wellness-bowl", "Colourful salad bowl"},
    {"wellness-breakfast", "Breakfast spread with fresh fruit"},
    {"wellness-walk", "Runner on an outdoor path"},
    {"hills", "Clouds lifting over a green mountain pass"},
    {"ridge", "Sunrise over a misty hillside"},
    {"trees", "A footbridge leading into the woods"},
    {"lake", "A cabin on the shore of a mountain lake"},
    {"mountains", "Pine trees beneath a granite cliff"},
    {"forest", "Sunlight falling on a forest path"},
    {"woodland", "Evergreens framing a clear mountain stream"},
    {"pines", "A winding path under misty pines"},
    {"reflection", "Pink mountain peaks reflected in still water"},
    {"sunbeams", "Sunbeams falling across a rocky green ridge"},
    {"boats", "Wooden boats beside a mountain jetty"},
    {"meadow", "A deer grazing below a granite dome"},
    {"hikers", "Two hikers walking towards snowy peaks"},
    {"peak", "Snowy peaks above a valley"},
    {"1494790108377", "Sample portrait 1"},
    {"1500648767791", "Sample portrait 2"},
    {"1531123897727", "Sample portrait 3"},
    {"1506794778202", "Sample portrait 4"},
    {"1534528741775", "Sample portrait 5"},
    {"1507003211169", "Sample portrait 6"},
    {"1499952127939", "Sample portrait 7"},
    {"1504257432389", "Sample portrait 8"},
    {"1507591064344", "Sample portrait 9"},
    {"1508214751196", "Sample portrait 10"},
    {"1517841905240", "Sample portrait 11"},
    {"1519345182560", "Sample portrait 12"},
    {"1520813792240", "Sample portrait 13"},
    {"1521119989659", "Sample portrait 14"},
    {"1521146764736", "Sample portrait 15"},
    {"1524504388940", "Sample portrait 16"},
    {"1526510747491", "Sample portrait 17"},
    {"1527980965255", "Sample portrait 18"},
    {"1531384441138", "Sample portrait 19"},
    {"1531427186611", "Sample portrait 20"},
    {"1534751516642", "Sample portrait 21"},
    {"1535713875002", "Sample portrait 22"},
    {"1539571696357", "Sample portrait 23"},
    {"1544005313", "Sample portrait 24"}
  ]

  @existing [
    {:cover, "Photo hero", "Heroes", "wellness-bowl",
     [
       {:title, "Heading", "h2", "Make space for yourself"},
       {:body, "Introduction", "p",
        "Explore how your temperament, daily habits and surroundings shape your wellbeing."},
       {:action, "Link text", "a", "Explore wellness"},
       {:image, "Background", "img", "wellness-bowl"}
     ]},
    {:split, "Split hero", "Heroes", "wellness-breakfast",
     [
       {:title, "Heading", "h2", "Find a rhythm that suits you"},
       {:body, "Introduction", "p", "Notice what gives you energy and make room for rest."},
       {:action, "Link text", "a", "Explore the programme"},
       {:image, "Photo", "img", "wellness-breakfast"}
     ]},
    {:grid, "Feature cards", "Content", "wellness-bowl",
     [
       {:title, "Heading", "h2", "Everyday wellness"},
       {:first, "First card", "li:first-child h3", "Temperament"},
       {:body, "Description", "li:first-child p",
        "Get to know the ways you respond to everyday life."},
       {:image, "First photo", "li:first-child img", "journal"},
       {:second, "Second card", "li:nth-child(2) h3", "Eating well"},
       {:second_body, "Description", "li:nth-child(2) p",
        "Make time for meals that work for your day."},
       {:second_image, "Second photo", "li:nth-child(2) img", "kitchen"},
       {:third, "Third card", "li:last-child h3", "Rest and movement"},
       {:third_body, "Description", "li:last-child p",
        "Find a balance of rest and movement that feels right for you."},
       {:third_image, "Third photo", "li:last-child img", "class"}
     ]},
    {:slides, "Photo gallery", "Media", "wellness-breakfast",
     [
       {:title, "Heading", "h2", "Moments in your day"},
       {:first, "First caption", "li:first-child figcaption", "A conversation with friends"},
       {:image, "First photo", "li:first-child img", "conversation"},
       {:second, "Second caption", "li:nth-child(2) figcaption", "A stretch after work"},
       {:second_image, "Second photo", "li:nth-child(2) img", "stretch"},
       {:third, "Third caption", "li:last-child figcaption", "Time to recharge"},
       {:third_image, "Third photo", "li:last-child img", "rest"}
     ]},
    {:questions, "FAQ", "Content", "wellness-walk",
     [
       {:title, "Heading", "h2", "Getting started"},
       {:intro, "Introduction", "p", "Questions about our four-week programme."},
       {:first, "First question", "details:first-child summary", "What will I learn?"},
       {:body, "Answer", "details:first-child .photo-faq__answer",
        "You’ll look at what gives you energy and how to plan meals, movement and rest around your temperament."},
       {:second, "Second question", "details:nth-child(2) summary", "How long is the programme?"},
       {:second_body, "Answer", "details:nth-child(2) .photo-faq__answer",
        "There are four weeks of lessons, each with an activity to try in your own time."},
       {:third, "Third question", "details:last-child summary", "Can I work at my own pace?"},
       {:third_body, "Answer", "details:last-child .photo-faq__answer",
        "Yes. Make time for each lesson when it suits you."}
     ]},
    {:callout, "Action row", "Actions", "wellness-breakfast",
     [
       {:title, "Heading", "h2", "Start with a question"},
       {:body, "Introduction", "p", "Find out what the programme covers."},
       {:action, "Link text", "a span", "Read the FAQ"}
     ]},
    {:jakarta_media, "Jakarta Media", "Media", "wellness-bowl",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Everyday wellbeing"},
       {:title, "Heading", "h2", "Make time to recharge"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Rest can look different for each of us. Notice what helps you feel ready for the day."},
       {:image, "Photo 1", "[data-photo=\"1\"]", "lotus"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "pause"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "reflection"},
       {:tag, "Feature label", ".jakarta__note .trail-copy__label", "A moment for you"},
       {:first, "Feature heading", "h3", "Pause and check in"},
       {:second_body, "Feature description", ".jakarta__note p:last-child",
        "Take a moment to notice how you feel and what you need."},
       {:video, "Video URL", "video", "/images/guide/flower.mp4"}
     ]},
    {:tango, "Tango CTA", "Actions", "wellness-walk",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your wellness rhythm"},
       {:title, "Heading", "h2", "Make room for wellbeing"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Explore small, practical ways to make time for eating, rest and movement."},
       {:action, "Link text", "a span", "Explore the programme"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "friends"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "journal"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "kitchen"}
     ]},
    {:uniform, "Uniform CTA", "Actions", "wellness-breakfast",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Everyday moments"},
       {:title, "Heading", "h2", "A little time for yourself"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "See ideas for making space for wellbeing throughout your day."},
       {:action, "Link text", "a span", "View the gallery"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "pause"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "journal"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "class"}
     ]},
    {:bravo, "Gallery Bravo", "Media", "wellness-walk",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "wellness-walk"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "wellness-breakfast"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "wellness-bowl"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "wellness-bowl"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "wellness-breakfast"},
       {:action, "Gallery link", ".bravo__more strong", "See all 7 photos"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "wellness-bowl"},
       {:seventh_image, "Photo 7", "[data-photo=\"7\"]", "wellness-breakfast"}
     ]},
    {:jakarta_testimonials, "Jakarta Testimonials", "Content", "wellness-bowl",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your stories"},
       {:title, "Heading", "h2", "Making space for wellbeing"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "A few reflections on making time for everyday wellbeing."},
       {:quote, "Quote 1", ".jakarta__story:nth-of-type(1) blockquote",
        "I started paying attention to when I need a break. It has helped me plan my day with more care."},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Name", ".jakarta__story:nth-of-type(1) strong", "Mia"},
       {:role, "Byline", ".jakarta__story:nth-of-type(1) span", "Programme participant"},
       {:rating, "Score", ".jakarta__rating strong", "4.9"},
       {:rating_label, "Score label", ".jakarta__rating span", "Average rating"},
       {:count, "Review count", ".jakarta__rating p", "From 128 reviews"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "wellness-bowl"},
       {:second_quote, "Quote 2", ".jakarta__story:nth-of-type(2) blockquote",
        "I liked having time to think about what gives me energy."},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "1500648767791"},
       {:second_name, "Name", ".jakarta__story:nth-of-type(2) strong", "Ben"},
       {:second_role, "Byline", ".jakarta__story:nth-of-type(2) span", "Programme participant"},
       {:third_quote, "Quote 3", ".jakarta__story:nth-of-type(3) blockquote",
        "The lessons gave me a chance to reflect on my daily routine."},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "1531123897727"},
       {:third_name, "Name", ".jakarta__story:nth-of-type(3) strong", "Lindi"},
       {:third_role, "Byline", ".jakarta__story:nth-of-type(3) span", "Programme participant"}
     ]},
    {:golf, "Golf CTA", "Actions", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your wellness rhythm"},
       {:title, "Heading", "h2", "Get to know your rhythm"},
       {:body, "Introduction", ".trail-copy > p:last-of-type",
        "Join a four-week programme about temperament, energy, eating, rest and movement."},
       {:action, "Link text", "a span", "Explore the programme"},
       {:secondary, "Second link", "a + a", "Read the FAQ"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:quote, "Quote 1", ".golf__people figure:nth-child(1) q", "Time to reflect."},
       {:name, "Name", ".golf__people figure:nth-child(1) strong", "Mia"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:second_quote, "Quote 2", ".golf__people figure:nth-child(2) q", "A helpful pause."},
       {:second_name, "Name", ".golf__people figure:nth-child(2) strong", "Ben"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:third_quote, "Quote 3", ".golf__people figure:nth-child(3) q", "Made time for rest."},
       {:third_name, "Name", ".golf__people figure:nth-child(3) strong", "Lindi"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "1506794778202"},
       {:fourth_quote, "Quote 4", ".golf__people figure:nth-child(4) q", "Something for me."},
       {:fourth_name, "Name", ".golf__people figure:nth-child(4) strong", "Finn"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "1534528741775"},
       {:fifth_quote, "Quote 5", ".golf__people figure:nth-child(5) q", "A fresh perspective."},
       {:fifth_name, "Name", ".golf__people figure:nth-child(5) strong", "Anna"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "1507003211169"},
       {:sixth_quote, "Quote 6", ".golf__people figure:nth-child(6) q", "A useful reminder."},
       {:sixth_name, "Name", ".golf__people figure:nth-child(6) strong", "Sam"}
     ]},
    {:testimonial_charlie, "Testimonial Charlie", "Content", "wellness-breakfast",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "wellness-breakfast"},
       {:title, "Heading", "h2", "A moment to pause"},
       {:body, "Quote", "blockquote",
        "I used to fill every spare moment. Now I try to notice when I need some quiet and make space for it."},
       {:name, "Attribution", "figcaption", "Mia Jacobs"}
     ]},
    {:alpha_email, "Alpha Email", "Actions", "wellness-bowl",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Wellness notes"},
       {:title, "Heading", "h2", "A note for your week"},
       {:body, "Introduction", ".alpha-email__content > p",
        "Ideas for thinking about temperament, rest and everyday wellbeing."},
       {:action, "Button text", "button", "Sign me up"},
       {:privacy, "Privacy note", "details p",
        "This example checks the email format in your browser. It does not send or store your address."}
     ]},
    {:alpha_split_email, "Alpha Split Email", "Actions", "wellness-walk",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Wellness notes"},
       {:title, "Heading", "h2", "Make time for yourself"},
       {:body, "Introduction", ".alpha-email__content > p",
        "Receive ideas for reflecting on your habits and making time for rest."},
       {:action, "Button text", "button", "Sign me up"},
       {:privacy, "Privacy note", "details p",
        "This example checks the email format in your browser. It does not send or store your address."}
     ]},
    {:echo, "Pricing Echo", "Pricing", "wellness-breakfast",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Wellness plans"},
       {:title, "Heading", "h2", "Choose a plan"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Compare the learning resources included in each example plan."},
       {:plan1_name, "1 · Plan", "article:nth-child(1) h3", "Solo"},
       {:plan1_month, "1 · Monthly price", "article:nth-child(1) .echo-plan__monthly strong",
        "R49"},
       {:plan1_year, "1 · Yearly price", "article:nth-child(1) .echo-plan__yearly strong",
        "R490"},
       {:plan1_action, "1 · Link text", "article:nth-child(1) a", "Explore the plan"},
       {:plan1_includes, "1 · Benefits heading", "article:nth-child(1) > p", "For one person"},
       {:plan1_feature1, "1 · Benefit 1", "article:nth-child(1) li:nth-child(1)",
        "Wellness lessons"},
       {:plan1_feature2, "1 · Benefit 2", "article:nth-child(1) li:nth-child(2)",
        "Reflection prompts"},
       {:plan1_feature3, "1 · Benefit 3", "article:nth-child(1) li:nth-child(3)", "Weekly notes"},
       {:plan2_name, "2 · Plan", "article:nth-child(2) h3", "Everyday"},
       {:plan2_month, "2 · Monthly price", "article:nth-child(2) .echo-plan__monthly strong",
        "R89"},
       {:plan2_year, "2 · Yearly price", "article:nth-child(2) .echo-plan__yearly strong",
        "R890"},
       {:plan2_action, "2 · Link text", "article:nth-child(2) a", "Explore the plan"},
       {:plan2_includes, "2 · Benefits heading", "article:nth-child(2) > p",
        "Everything in Solo, plus"},
       {:plan2_feature1, "2 · Benefit 1", "article:nth-child(2) li:nth-child(1)",
        "Rest resources"},
       {:plan2_feature2, "2 · Benefit 2", "article:nth-child(2) li:nth-child(2)",
        "Energy reflections"},
       {:plan2_feature3, "2 · Benefit 3", "article:nth-child(2) li:nth-child(3)",
        "Saved lessons"},
       {:plan3_badge, "3 · Badge", "article:nth-child(3) .echo-plan__badge", "Popular"},
       {:plan3_name, "3 · Plan", "article:nth-child(3) h3", "Together"},
       {:plan3_month, "3 · Monthly price", "article:nth-child(3) .echo-plan__monthly strong",
        "R129"},
       {:plan3_year, "3 · Yearly price", "article:nth-child(3) .echo-plan__yearly strong",
        "R1290"},
       {:plan3_action, "3 · Link text", "article:nth-child(3) a", "Explore the plan"},
       {:plan3_includes, "3 · Benefits heading", "article:nth-child(3) > p",
        "Everything in Everyday, plus"},
       {:plan3_feature1, "3 · Benefit 1", "article:nth-child(3) li:nth-child(1)",
        "Four profiles"},
       {:plan3_feature2, "3 · Benefit 2", "article:nth-child(3) li:nth-child(2)",
        "Shared calendar"},
       {:plan3_feature3, "3 · Benefit 3", "article:nth-child(3) li:nth-child(3)",
        "Group discussions"},
       {:plan4_name, "4 · Plan", "article:nth-child(4) h3", "Community"},
       {:plan4_month, "4 · Monthly price", "article:nth-child(4) .echo-plan__monthly strong",
        "R249"},
       {:plan4_year, "4 · Yearly price", "article:nth-child(4) .echo-plan__yearly strong",
        "R2490"},
       {:plan4_action, "4 · Link text", "article:nth-child(4) a", "Explore the plan"},
       {:plan4_includes, "4 · Benefits heading", "article:nth-child(4) > p",
        "Everything in Together, plus"},
       {:plan4_feature1, "4 · Benefit 1", "article:nth-child(4) li:nth-child(1)",
        "Up to 20 members"},
       {:plan4_feature2, "4 · Benefit 2", "article:nth-child(4) li:nth-child(2)",
        "Community noticeboard"},
       {:plan4_feature3, "4 · Benefit 3", "article:nth-child(4) li:nth-child(3)",
        "Shared lesson collections"}
     ]},
    {:whiskey, "Content Whiskey", "Content", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "A letter from Mia"},
       {:title, "Heading", "h2", "A note about getting started"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "A few words from Mia, your wellness facilitator."},
       {:first, "Greeting", "article > p:first-child", "Hello,"},
       {:body, "Opening", "article > p:nth-child(2)",
        "It can be difficult to make time for yourself when your days are full. This programme is a chance to pause and notice what you need."},
       {:second_body, "Middle", "article > p:nth-child(3)",
        "We will explore how temperament relates to everyday routines, including eating, rest and movement. You can take each lesson at your own pace."},
       {:third_body, "Closing", "article > p:nth-child(4)",
        "You do not need to have it all worked out before you begin."},
       {:signature, "Signature", ".whiskey__signature", "Mia"},
       {:image, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Author", "strong", "Mia Jacobs"},
       {:role, "Role", "footer span", "Wellness facilitator"}
     ]},
    {:north, "Image Group North", "Media", "wellness-walk",
     [
       {:image, "Photo 1", "[data-photo=\"1\"]", "pause"},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "kitchen"},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "friends"},
       {:fourth_image, "Photo 4", "[data-photo=\"4\"]", "lotus"},
       {:fifth_image, "Photo 5", "[data-photo=\"5\"]", "class"},
       {:sixth_image, "Photo 6", "[data-photo=\"6\"]", "rest"},
       {:seventh_image, "Photo 7", "[data-photo=\"7\"]", "journal"},
       {:eighth_image, "Photo 8", "[data-photo=\"8\"]", "stretch"}
     ]},
    {:faq_charlie, "FAQ Charlie", "Content", "wellness-breakfast",
     [
       {:action, "Link text", "a", "Explore the programme"},
       {:label, "Eyebrow", ".trail-copy__label", "Getting started"},
       {:title, "Heading", "h2", "Programme questions"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Here is what to expect from Your wellness rhythm."},
       {:question1, "Question 1", "dl > div:nth-child(1) dt", "Can I take part on my own?"},
       {:body, "Answer 1", "dl > div:nth-child(1) dd",
        "Yes. You can work through the lessons on your own."},
       {:question2, "Question 2", "dl > div:nth-child(2) dt", "What does the programme cover?"},
       {:second_body, "Answer 2", "dl > div:nth-child(2) dd",
        "The lessons cover temperament, energy, eating, rest and movement."},
       {:question3, "Question 3", "dl > div:nth-child(3) dt", "How long does it take?"},
       {:third_body, "Answer 3", "dl > div:nth-child(3) dd",
        "The programme is designed for four weeks."}
     ]},
    {:dallas, "Feature Dallas", "Content", "wellness-bowl",
     [
       {:action, "Link text", "a", "Explore the programme"},
       {:label, "Eyebrow", ".trail-copy__label", "Everyday wellness"},
       {:title, "Heading", "h2", "Make space in your day"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Consider the routines that help you make time for yourself."},
       {:stop1, "Feature 1", "li:nth-child(1) h3", "Eat"},
       {:body, "Description 1", "li:nth-child(1) p", "Make time for a meal that suits your day."},
       {:image, "Photo 1", "[data-photo=\"1\"]", "journal"},
       {:stop2, "Feature 2", "li:nth-child(2) h3", "Rest"},
       {:second_body, "Description 2", "li:nth-child(2) p", "Notice when you need a break."},
       {:second_image, "Photo 2", "[data-photo=\"2\"]", "kitchen"},
       {:stop3, "Feature 3", "li:nth-child(3) h3", "Move"},
       {:third_body, "Description 3", "li:nth-child(3) p", "Choose movement you enjoy."},
       {:third_image, "Photo 3", "[data-photo=\"3\"]", "class"}
     ]},
    {:lost_password_bravo, "Lost Password Bravo", "Account", "lake",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p",
        "Enter the email address you used to create your account."},
       {:title, "Heading", "h2", "Lost your password?"},
       {:action, "Button text", "button", "Get reset link"},
       {:image, "Background", "img", "lake"}
     ]},
    {:reset_password_bravo, "Reset Password Bravo", "Account", "ridge",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p", "Choose a new password for your account."},
       {:title, "Heading", "h2", "Reset your password"},
       {:action, "Button text", "button", "Reset password"},
       {:image, "Background", "img", "ridge"}
     ]},
    {:login_bravo, "Login Bravo", "Account", "pines",
     [
       {:brand, "Brand", "header strong", "NewYou"},
       {:body, "Introduction", "header p", "Log in to continue your wellness journey."},
       {:title, "Heading", "h2", "Welcome back"},
       {:action, "Button text", "button", "Log in"},
       {:image, "Background", "img", "pines"}
     ]},
    {:indigo, "CTA Indigo", "Actions", "1531123897727",
     [
       {:action, "Link text", "a", "Meet the community"},
       {:label, "Eyebrow", ".trail-copy__label", "Wellness together"},
       {:title, "Heading", "h2", "Get to know the NewYou community"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Explore practical ideas for understanding yourself and caring for your wellbeing."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "1506794778202"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "1534528741775"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "1507003211169"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "1499952127939"},
       {:image_8, "Photo 8", "[data-photo=\"8\"]", "1504257432389"},
       {:image_9, "Photo 9", "[data-photo=\"9\"]", "1507591064344"},
       {:image_10, "Photo 10", "[data-photo=\"10\"]", "1508214751196"},
       {:image_11, "Photo 11", "[data-photo=\"11\"]", "1517841905240"},
       {:image_12, "Photo 12", "[data-photo=\"12\"]", "1519345182560"},
       {:image_13, "Photo 13", "[data-photo=\"13\"]", "1520813792240"},
       {:image_14, "Photo 14", "[data-photo=\"14\"]", "1521119989659"},
       {:image_15, "Photo 15", "[data-photo=\"15\"]", "1521146764736"},
       {:image_16, "Photo 16", "[data-photo=\"16\"]", "1524504388940"},
       {:image_17, "Photo 17", "[data-photo=\"17\"]", "1526510747491"},
       {:image_18, "Photo 18", "[data-photo=\"18\"]", "1527980965255"},
       {:image_19, "Photo 19", "[data-photo=\"19\"]", "1531384441138"},
       {:image_20, "Photo 20", "[data-photo=\"20\"]", "1531427186611"},
       {:image_21, "Photo 21", "[data-photo=\"21\"]", "1534751516642"},
       {:image_22, "Photo 22", "[data-photo=\"22\"]", "1535713875002"},
       {:image_23, "Photo 23", "[data-photo=\"23\"]", "1539571696357"},
       {:image_24, "Photo 24", "[data-photo=\"24\"]", "1544005313"}
     ]},
    {:zulu, "Feature Zulu", "Content", "trees",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Everyday wellness"},
       {:title, "Heading", "h2", "Make space for your wellbeing"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Small choices can help you make time for what matters to you."},
       {:tag1, "Group label", ".zulu__group:nth-of-type(1) > p", "Get to know yourself"},
       {:group1, "Group heading", ".zulu__group:nth-of-type(1) h3", "Notice your needs"},
       {:title1, "Feature 1", ".zulu__group:nth-of-type(1) li:nth-child(1) h4",
        "Notice your energy"},
       {:text1, "Description 1", ".zulu__group:nth-of-type(1) li:nth-child(1) p",
        "Think about when you feel most alert during the day."},
       {:title2, "Feature 2", ".zulu__group:nth-of-type(1) li:nth-child(2) h4",
        "Consider your temperament"},
       {:text2, "Description 2", ".zulu__group:nth-of-type(1) li:nth-child(2) p",
        "Notice whether time alone or with others helps you recharge."},
       {:title3, "Feature 3", ".zulu__group:nth-of-type(1) li:nth-child(3) h4",
        "Make room for rest"},
       {:text3, "Description 3", ".zulu__group:nth-of-type(1) li:nth-child(3) p",
        "Set aside a few quiet minutes when you need them."},
       {:tag2, "Group label", ".zulu__group:nth-of-type(2) > p", "In everyday life"},
       {:group2, "Group heading", ".zulu__group:nth-of-type(2) h3", "Try what works for you"},
       {:title4, "Feature 4", ".zulu__group:nth-of-type(2) li:nth-child(1) h4", "Plan a meal"},
       {:text4, "Description 4", ".zulu__group:nth-of-type(2) li:nth-child(1) p",
        "Choose a meal you enjoy and make time to eat it."},
       {:title5, "Feature 5", ".zulu__group:nth-of-type(2) li:nth-child(2) h4", "Move your body"},
       {:text5, "Description 5", ".zulu__group:nth-of-type(2) li:nth-child(2) p",
        "Choose a form of movement that suits your day."},
       {:title6, "Feature 6", ".zulu__group:nth-of-type(2) li:nth-child(3) h4", "Stay connected"},
       {:text6, "Description 6", ".zulu__group:nth-of-type(2) li:nth-child(3) p",
        "Make time for someone you enjoy talking to."}
     ]},
    {:timeline_bravo, "Timeline Bravo", "Content", "mountains",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Our story"},
       {:title, "Heading", "h2", "A wellness rhythm"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Explore everyday practices at your own pace."},
       {:year1, "Year 1", "li:nth-child(1) strong", "Start"},
       {:title1, "Event 1", "li:nth-child(1) h3", "Get curious"},
       {:text1, "Description 1", "li:nth-child(1) p", "Notice what your days look like now."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "pines"},
       {:year2, "Year 2", "li:nth-child(2) strong", "Next"},
       {:title2, "Event 2", "li:nth-child(2) h3", "Understand your temperament"},
       {:text2, "Description 2", "li:nth-child(2) p",
        "Consider how you respond to the world around you."},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:year3, "Year 3", "li:nth-child(3) strong", "Then"},
       {:title3, "Event 3", "li:nth-child(3) h3", "Notice your energy"},
       {:text3, "Description 3", "li:nth-child(3) p", "Pay attention to what gives you energy."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "lake"},
       {:year4, "Year 4", "li:nth-child(4) strong", "Next"},
       {:title4, "Event 4", "li:nth-child(4) h3", "Think about food"},
       {:text4, "Description 4", "li:nth-child(4) p", "Make time for meals you enjoy."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "hills"},
       {:year5, "Year 5", "li:nth-child(5) strong", "Then"},
       {:title5, "Event 5", "li:nth-child(5) h3", "Make time to move"},
       {:text5, "Description 5", "li:nth-child(5) p", "Choose movement that fits your routine."},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "mountains"},
       {:year6, "Year 6", "li:nth-child(6) strong", "Continue"},
       {:title6, "Event 6", "li:nth-child(6) h3", "Rest and reflect"},
       {:text6, "Description 6", "li:nth-child(6) p", "Notice what helps you recharge."},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "woodland"}
     ]},
    {:article_juliet, "Article Juliet", "Content", "lake",
     [
       {:label, "Eyebrow", ".trail-copy__label", "The journal"},
       {:title, "Heading", "h2", "Ideas for everyday wellbeing"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:date1, "Date 1", "article:nth-of-type(1) .juliet-articles__media span", "12 May 2026"},
       {:tag1, "Category 1", "article:nth-of-type(1) p:first-child", "Rest"},
       {:headline1, "Headline 1", "article:nth-of-type(1) a",
        "How your temperament shapes the way you rest"},
       {:text1, "Summary 1", "article:nth-of-type(1) h3 + p",
        "Consider the kinds of rest that feel right for you."},
       {:name1, "Author 1", "article:nth-of-type(1) small", "Mia Jacobs"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:date2, "Date 2", "article:nth-of-type(2) .juliet-articles__media span", "3 April 2026"},
       {:tag2, "Category 2", "article:nth-of-type(2) p:first-child", "People"},
       {:headline2, "Headline 2", "article:nth-of-type(2) a", "Making time to recharge"},
       {:text2, "Summary 2", "article:nth-of-type(2) h3 + p",
        "Mia shares ideas for finding a little space in a busy day."},
       {:name2, "Author 2", "article:nth-of-type(2) small", "Ben Adams"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"},
       {:date3, "Date 3", "article:nth-of-type(3) .juliet-articles__media span", "18 March 2026"},
       {:tag3, "Category 3", "article:nth-of-type(3) p:first-child", "Food"},
       {:headline3, "Headline 3", "article:nth-of-type(3) a",
        "A breakfast that works for your morning"},
       {:text3, "Summary 3", "article:nth-of-type(3) h3 + p",
        "Simple ideas for making time for breakfast."},
       {:name3, "Author 3", "article:nth-of-type(3) small", "Lindi Botha"}
     ]},
    {:image_juliet, "Image Group Juliet", "Media", "woodland",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "ridge"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "forest"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "hills"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "peak"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "trees"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "lake"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "pines"},
       {:image_8, "Photo 8", "[data-photo=\"8\"]", "woodland"},
       {:image_9, "Photo 9", "[data-photo=\"9\"]", "mountains"}
     ]},
    {:romeo, "Feature Romeo", "Content", "wellness-breakfast",
     [
       {:action, "Link text", "a", "Browse the library"},
       {:label, "Eyebrow", ".trail-copy__label", "Your wellbeing"},
       {:title, "Heading", "h2", "What works for you?"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Would you rather exercise with a friend or on your own? Explore how your preferences can shape everyday choices."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "conversation"},
       {:name1, "Card 1", "button:nth-child(1) strong", "Temperament"},
       {:text1, "Description 1", "button:nth-child(1) span",
        "Get to know how you respond to the world around you."},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "wellness-bowl"},
       {:name2, "Card 2", "button:nth-child(2) strong", "Food"},
       {:text2, "Description 2", "button:nth-child(2) span", "Make space for meals you enjoy."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "class"},
       {:name3, "Card 3", "button:nth-child(3) strong", "Movement"},
       {:text3, "Description 3", "button:nth-child(3) span",
        "Find ways to move that suit your day."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "rest"},
       {:name4, "Card 4", "button:nth-child(4) strong", "Rest"},
       {:text4, "Description 4", "button:nth-child(4) span", "Notice what helps you recharge."}
     ]},
    {:pricing_charlie, "Pricing Charlie", "Pricing", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Membership"},
       {:title, "Heading", "h2", "Choose a wellness plan"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Explore the sample options and find a place to start."},
       {:plan1_name, "1 · Plan", "article:nth-of-type(1) h3", "Explore"},
       {:plan1_body, "1 · Summary", "article:nth-of-type(1) h3 + p",
        "Get to know NewYou and explore wellness ideas."},
       {:plan1_month, "1 · Monthly", "article:nth-of-type(1) .charlie-pricing__monthly strong",
        "R0"},
       {:plan1_year, "1 · Yearly", "article:nth-of-type(1) .charlie-pricing__yearly strong",
        "R0"},
       {:plan1_action, "1 · Action", "article:nth-of-type(1) a", "Explore articles"},
       {:plan1_includes, "1 · List heading", "article:nth-of-type(1) h4", "Included"},
       {:plan1_benefit1, "1 · Benefit 1", "article:nth-of-type(1) li:nth-child(1)",
        "Wellness articles"},
       {:plan1_benefit2, "1 · Benefit 2", "article:nth-of-type(1) li:nth-child(2)",
        "Practical ideas"},
       {:plan1_benefit3, "1 · Benefit 3", "article:nth-of-type(1) li:nth-child(3)",
        "Community stories"},
       {:plan2_name, "2 · Plan", "article:nth-of-type(2) h3", "Everyday"},
       {:plan2_body, "2 · Summary", "article:nth-of-type(2) h3 + p",
        "Make time for your own wellbeing."},
       {:plan2_month, "2 · Monthly", "article:nth-of-type(2) .charlie-pricing__monthly strong",
        "R89"},
       {:plan2_year, "2 · Yearly", "article:nth-of-type(2) .charlie-pricing__yearly strong",
        "R890"},
       {:plan2_action, "2 · Action", "article:nth-of-type(2) a", "Explore wellness"},
       {:plan2_includes, "2 · List heading", "article:nth-of-type(2) h4", "Included"},
       {:plan2_benefit1, "2 · Benefit 1", "article:nth-of-type(2) li:nth-child(1)",
        "All Explore articles"},
       {:plan2_benefit2, "2 · Benefit 2", "article:nth-of-type(2) li:nth-child(2)",
        "Wellness lessons"},
       {:plan2_benefit3, "2 · Benefit 3", "article:nth-of-type(2) li:nth-child(3)",
        "Saved resources"},
       {:plan2_benefit4, "2 · Benefit 4", "article:nth-of-type(2) li:nth-child(4)",
        "Reflection prompts"},
       {:plan3_name, "3 · Plan", "article:nth-of-type(3) h3", "Together"},
       {:plan3_body, "3 · Summary", "article:nth-of-type(3) h3 + p",
        "Explore wellness with others."},
       {:plan3_month, "3 · Monthly", "article:nth-of-type(3) .charlie-pricing__monthly strong",
        "R149"},
       {:plan3_year, "3 · Yearly", "article:nth-of-type(3) .charlie-pricing__yearly strong",
        "R1490"},
       {:plan3_action, "3 · Action", "article:nth-of-type(3) a", "Meet the community"},
       {:plan3_includes, "3 · List heading", "article:nth-of-type(3) h4", "Included"},
       {:plan3_benefit1, "3 · Benefit 1", "article:nth-of-type(3) li:nth-child(1)",
        "All Everyday resources"},
       {:plan3_benefit2, "3 · Benefit 2", "article:nth-of-type(3) li:nth-child(2)",
        "Community conversations"},
       {:plan3_benefit3, "3 · Benefit 3", "article:nth-of-type(3) li:nth-child(3)",
        "Group sessions"},
       {:plan3_benefit4, "3 · Benefit 4", "article:nth-of-type(3) li:nth-child(4)",
        "Shared reflections"}
     ]},
    {:image_indigo, "Image Group Indigo", "Media", "meadow",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "hills"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "wellness-bowl"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "meadow"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "sunbeams"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "woodland"},
       {:image_7, "Photo 7", "[data-photo=\"7\"]", "peak"}
     ]},
    {:hotel, "Content Hotel", "Content", "wellness-bowl",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Everyday wellbeing"},
       {:title, "Heading", "h2", "Make space for yourself"},
       {:action, "Link text", "a", "Explore wellness"},
       {:point1, "Point 1", "dl div:nth-child(1) dt", "Notice your energy"},
       {:body, "Description 1", "dl div:nth-child(1) dd",
        "Think about the times of day when you feel most alert."},
       {:point2, "Point 2", "dl div:nth-child(2) dt", "Make time for food"},
       {:second_body, "Description 2", "dl div:nth-child(2) dd",
        "Plan a meal you enjoy and give yourself time to eat."},
       {:point3, "Point 3", "dl div:nth-child(3) dt", "Find your way to rest"},
       {:third_body, "Description 3", "dl div:nth-child(3) dd",
        "Choose a quiet moment or connect with someone you care about."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "lake"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "hills"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "meadow"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "wellness-bowl"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "trees"},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "forest"}
     ]},
    {:feature_uniform, "Feature Uniform", "Content", "friends",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Explore NewYou"},
       {:title, "Heading", "h2", "Wellness for everyday life"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Learn about temperament, share ideas and make time for yourself."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "sunbeams"},
       {:tag1, "Label 1", "article:nth-of-type(1) .trail-copy__label", "Your temperament"},
       {:heading1, "Feature 1", "article:nth-of-type(1) h3", "Get to know yourself"},
       {:body, "Description 1", "article:nth-of-type(1) h3 + p",
        "Consider how your temperament shapes your everyday preferences."},
       {:action1, "Link 1", "article:nth-of-type(1) a", "Explore wellness"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "wellness-walk"},
       {:tag2, "Label 2", "article:nth-of-type(2) .trail-copy__label", "The community"},
       {:heading2, "Feature 2", "article:nth-of-type(2) h3", "Meet the community"},
       {:second_body, "Description 2", "article:nth-of-type(2) h3 + p",
        "Share ideas and learn alongside others."},
       {:action2, "Link 2", "article:nth-of-type(2) a", "Meet the community"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "trees"},
       {:tag3, "Label 3", "article:nth-of-type(3) .trail-copy__label", "The journal"},
       {:heading3, "Feature 3", "article:nth-of-type(3) h3", "Read about rest"},
       {:third_body, "Description 3", "article:nth-of-type(3) h3 + p",
        "Explore how your temperament can shape the way you prefer to rest."},
       {:action3, "Link 3", "article:nth-of-type(3) a", "Read the article"}
     ]},
    {:process_delta, "Process Delta", "Content", "woodland",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your wellness rhythm"},
       {:title, "Heading", "h2", "A little time for yourself"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Explore five areas of everyday wellbeing."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "pines"},
       {:step1, "Step 1", "li:nth-child(1) h3", "Understand your temperament"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "trees"},
       {:step2, "Step 2", "li:nth-child(2) h3", "Notice your energy"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "woodland"},
       {:step3, "Step 3", "li:nth-child(3) h3", "Make time for food"},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "meadow"},
       {:step4, "Step 4", "li:nth-child(4) h3", "Choose movement"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "wellness-bowl"},
       {:step5, "Step 5", "li:nth-child(5) h3", "Make room for rest"}
     ]},
    {:foxtrot, "Content Foxtrot", "Content", "reflection",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "reflection"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "wellness-walk"},
       {:label, "Eyebrow", ".trail-copy__label", "Rest and recharge"},
       {:title, "Heading", "h2", "What does rest look like for you?"},
       {:body, "Opening", "h2 + p", "Rest can look different for each of us."},
       {:second_body, "Middle", "h2 + p + p",
        "Your temperament may shape whether you prefer quiet time or being with other people."},
       {:third_body, "Closing", "p:last-of-type",
        "Notice what leaves you feeling ready for the rest of your day."},
       {:action, "Link text", "a", "Read about rest"}
     ]},
    {:image_echo, "Image Group Echo", "Media", "lake",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "wellness-bowl"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "lake"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "woodland"}
     ]},
    {:timeline_alpha, "Timeline Alpha", "Content", "ridge",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your wellness rhythm"},
       {:title, "Heading", "h2", "Make time for wellbeing"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "A few ideas to explore as your routine changes."},
       {:date1, "Date 1", "li:nth-child(1) p:first-child", "12 February 2025"},
       {:event1, "Event 1", "li:nth-child(1) h3", "Notice your energy"},
       {:body, "Description 1", "li:nth-child(1) p:last-child",
        "Think about what gives you energy and what leaves you feeling tired."},
       {:date2, "Date 2", "li:nth-child(2) p:first-child", "9 May 2025"},
       {:event2, "Event 2", "li:nth-child(2) h3", "Make time for meals"},
       {:second_body, "Description 2", "li:nth-child(2) p:last-child",
        "Choose meals you enjoy and consider what fits your day."},
       {:date3, "Date 3", "li:nth-child(3) p:first-child", "18 October 2025"},
       {:event3, "Event 3", "li:nth-child(3) h3", "Make room for rest"},
       {:third_body, "Description 3", "li:nth-child(3) p:last-child",
        "Pay attention to the ways you prefer to recharge."}
     ]},
    {:november, "Feature November", "Content", "journal",
     [
       {:label, "Eyebrow", ".trail-copy__label", "Your daily check-in"},
       {:title, "Heading", "h2", "How has your day felt?"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Choose one question to reflect on. The answer might be different tomorrow."},
       {:heading1, "Feature 1", ".november__west li:nth-child(1) h3", "Energy"},
       {:text1, "Description 1", ".november__west li:nth-child(1) p",
        "When did you feel most alert?"},
       {:heading2, "Feature 2", ".november__west li:nth-child(2) h3", "Food"},
       {:text2, "Description 2", ".november__west li:nth-child(2) p",
        "Which meal kept you satisfied?"},
       {:heading3, "Feature 3", ".november__west li:nth-child(3) h3", "Movement"},
       {:text3, "Description 3", ".november__west li:nth-child(3) p",
        "What felt good in your body?"},
       {:heading4, "Feature 4", ".november__east li:nth-child(1) h3", "Connection"},
       {:text4, "Description 4", ".november__east li:nth-child(1) p",
        "Whose company did you enjoy?"},
       {:heading5, "Feature 5", ".november__east li:nth-child(2) h3", "Stress"},
       {:text5, "Description 5", ".november__east li:nth-child(2) p",
        "What took more effort than usual?"},
       {:heading6, "Feature 6", ".november__east li:nth-child(3) h3", "Rest"},
       {:text6, "Description 6", ".november__east li:nth-child(3) p",
        "What helped you switch off?"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "journal"}
     ]},
    {:footer_juliet, "Footer Juliet", "Footers", "forest",
     [
       {:group1, "Group 1", "nav div:nth-child(1) h3", "Wellness"},
       {:link1_1, "Link 1", "nav div:nth-child(1) a:nth-of-type(1)", "Temperament"},
       {:link1_2, "Link 2", "nav div:nth-child(1) a:nth-of-type(2)", "Daily habits"},
       {:link1_3, "Link 3", "nav div:nth-child(1) a:nth-of-type(3)", "Inspiration"},
       {:group2, "Group 2", "nav div:nth-child(2) h3", "Community"},
       {:link2_1, "Link 1", "nav div:nth-child(2) a:nth-of-type(1)", "Our team"},
       {:link2_2, "Link 2", "nav div:nth-child(2) a:nth-of-type(2)", "Our story"},
       {:link2_3, "Link 3", "nav div:nth-child(2) a:nth-of-type(3)", "Contact"},
       {:group3, "Group 3", "nav div:nth-child(3) h3", "Journal"},
       {:link3_1, "Link 1", "nav div:nth-child(3) a:nth-of-type(1)", "Latest posts"},
       {:link3_2, "Link 2", "nav div:nth-child(3) a:nth-of-type(2)", "Rest and energy"},
       {:link3_3, "Link 3", "nav div:nth-child(3) a:nth-of-type(3)", "Questions"},
       {:title, "Newsletter title", "section h2", "A Friday note from NewYou"},
       {:action, "Subscribe button", "button", "Sign me up"},
       {:heading, "Navigation heading", ".juliet-footer__links h2",
        "Where would you like to go?"},
       {:cta, "Call to action", ".juliet-footer__invite h2", "How do you recharge?"},
       {:body, "Description", ".juliet-footer__invite p",
        "Join our online conversation about temperament and rest. Bring a question or simply listen in."},
       {:link, "Action text", ".juliet-footer__invite a", "See the event"},
       {:copyright, "Copyright", "small", "© 2026 NewYou"}
     ]},
    {:success_bravo, "Success Page Bravo", "States", "forest",
     [
       {:label, "Eyebrow", ".trail-copy__label", "NewYou newsletter"},
       {:title, "Heading", "h2", "You’re on the list"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Look out for a short reflection in your inbox on Friday. This week, we’re looking at how different people unwind after a busy day."},
       {:video, "Video URL", "video", "/images/guide/flower.mp4"}
     ]},
    {:blog_bravo, "Blog Post Bravo", "Articles", "reflection",
     [
       {:date, "Date", "header p", "11 October 2026"},
       {:title, "Title", "h2", "The ten minutes between work and home"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "reflection"},
       {:body, "Opening", ".blog-bravo__body > p:first-child",
        "I used to shut my laptop and go straight into the kitchen. By the time someone asked what was for supper, I’d already answered a hundred questions that day."},
       {:first, "Subheading", ".blog-bravo__body h3", "A little time in between"},
       {:second_body, "Paragraph", ".blog-bravo__body h3 + p",
        "One evening I left my phone on the counter and took my tea outside. I sat there until the cup was empty. When I went back in, I actually wanted to hear about everyone’s day."},
       {:quote, "Quote", "blockquote",
        "I needed a few quiet minutes before I could enjoy the noise."},
       {:third_body, "Closing", ".blog-bravo__body > p:last-child",
        "My sister makes a call on her way home. Talking helps her leave work behind. We both need a way to mark the end of the day, and we’ve each found our own."},
       {:related, "Related heading", "footer h3", "More from the journal"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "rest"},
       {:link1, "First link", "footer a:first-of-type span",
        "How your temperament shapes the way you rest"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "journal"},
       {:link2, "Second link", "footer a:last-of-type span",
        "A note from Mia about getting started"}
     ]},
    {:profile_golf, "Profile Golf", "People", "1494790108377",
     [
       {:label, "Eyebrow", ".trail-copy__label", "People at NewYou"},
       {:title, "Heading", "h2", "Meet the team"},
       {:intro, "Introduction", ".trail-copy p:last-of-type",
        "Meet the people behind our programmes, conversations and weekly journal."},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name1, "Name 1", "li:nth-child(1) h3", "Mia Jacobs"},
       {:role1, "Role 1", "li:nth-child(1) p", "Wellness facilitator"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1500648767791"},
       {:name2, "Name 2", "li:nth-child(2) h3", "Ben Adams"},
       {:role2, "Role 2", "li:nth-child(2) p", "Community host"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "1531123897727"},
       {:name3, "Name 3", "li:nth-child(3) h3", "Lindi Botha"},
       {:role3, "Role 3", "li:nth-child(3) p", "Journal editor"}
     ]},
    {:victor, "Hero Victor", "Heroes", "pause",
     [
       {:point1, "Point 1", "li:nth-child(1) h3", "Know yourself"},
       {:text1, "Description 1", "li:nth-child(1) p",
        "Notice what gives you energy and what drains it."},
       {:point2, "Point 2", "li:nth-child(2) h3", "Care for your health"},
       {:text2, "Description 2", "li:nth-child(2) p",
        "Find meals and movement you look forward to."},
       {:point3, "Point 3", "li:nth-child(3) h3", "Build a routine"},
       {:text3, "Description 3", "li:nth-child(3) p",
        "Try one change and see how it fits your week."},
       {:title, "Headline", "h2", "Wellness that fits who you are"},
       {:body, "Introduction", "header p",
        "Your temperament shapes how you handle stress, connect with people and recharge. Discover what that means for your health, from the food you eat to the way you rest."},
       {:action, "Action", "a", "Discover how you recharge"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "pause"}
     ]},
    {:contact_golf, "Contact Golf", "Contact", "hills",
     [
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "conversation"},
       {:title, "Title", "h2", "Get in touch"},
       {:place, "Meeting point", ".contact-golf__map strong", "NewYou studio"},
       {:heading, "Form title", "h3", "Ask the team"},
       {:action, "Button text", "button", "Send message"}
     ]},
    {:patel_cards, "Neil Patel Cards", "Articles", "rest",
     [
       {:badge, "Ribbon", ".journal-card__ribbon", "New"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "rest"},
       {:category1, "1 · Category", "article:nth-child(1) .journal-card__meta > span",
        "Temperament"},
       {:minutes1, "1 · Read time",
        "article:nth-child(1) .journal-card__meta small > span:last-child", "3 min"},
       {:headline1, "1 · Title", "article:nth-child(1) h3 a",
        "How your temperament shapes the way you rest"},
       {:summary1, "1 · Summary", "article:nth-child(1) .journal-card__copy > p",
        "A full table of friends can leave one person refreshed and another ready for silence. What works for you?"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "1494790108377"},
       {:author1, "1 · Author", "article:nth-child(1) footer strong", "Mia Jacobs"},
       {:role1, "1 · Role", "article:nth-child(1) footer p", "Wellness facilitator"},
       {:date1, "1 · Date", "article:nth-child(1) footer small > span:last-child", "12 Oct 2026"},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "reflection"},
       {:category2, "2 · Category", "article:nth-child(2) .journal-card__meta > span",
        "Everyday health"},
       {:minutes2, "2 · Read time",
        "article:nth-child(2) .journal-card__meta small > span:last-child", "3 min"},
       {:headline2, "2 · Title", "article:nth-child(2) h3 a",
        "The ten minutes between work and home"},
       {:summary2, "2 · Summary", "article:nth-child(2) .journal-card__copy > p",
        "Lindi shares the small change that made family suppers feel less rushed."},
       {:image_4, "Photo 4", "[data-photo=\"4\"]", "1531123897727"},
       {:author2, "2 · Author", "article:nth-child(2) footer strong", "Lindi Botha"},
       {:role2, "2 · Role", "article:nth-child(2) footer p", "Journal editor"},
       {:date2, "2 · Date", "article:nth-child(2) footer small > span:last-child", "11 Oct 2026"},
       {:image_5, "Photo 5", "[data-photo=\"5\"]", "journal"},
       {:category3, "3 · Category", "article:nth-child(3) .journal-card__meta > span",
        "Getting started"},
       {:minutes3, "3 · Read time",
        "article:nth-child(3) .journal-card__meta small > span:last-child", "2 min"},
       {:headline3, "3 · Title", "article:nth-child(3) h3 a",
        "A note from Mia about getting started"},
       {:summary3, "3 · Summary", "article:nth-child(3) .journal-card__copy > p",
        "What can you try when your week is already full? Start with one part of your day."},
       {:image_6, "Photo 6", "[data-photo=\"6\"]", "1494790108377"},
       {:author3, "3 · Author", "article:nth-child(3) footer strong", "Mia Jacobs"},
       {:role3, "3 · Role", "article:nth-child(3) footer p", "Wellness facilitator"},
       {:date3, "3 · Date", "article:nth-child(3) footer small > span:last-child", "8 Oct 2026"}
     ]},
    {:patel_article, "Neil Patel Blog Post", "Articles", "rest",
     [
       {:title, "Article title", "h2", "How your temperament shapes the way you rest"},
       {:image_1, "Photo 1", "[data-photo=\"1\"]", "1494790108377"},
       {:name, "Author", ".field-guide__byline strong", "Mia Jacobs"},
       {:role, "Byline", ".field-guide__byline p", "Wellness facilitator"},
       {:date, "Date", ".field-guide__byline small:first-child", "12 October 2026"},
       {:duration, "Reading time", ".field-guide__byline small:last-child", "3 min read"},
       {:image_2, "Photo 2", "[data-photo=\"2\"]", "rest"},
       {:chapter1, "Section 1", "#lake-essentials h3", "What feels like a break?"},
       {:paragraph1, "Paragraph 1", "#lake-essentials p",
        "Imagine a free hour after a full week. Would you call a friend, put on music and cook, or sit somewhere quiet? Each could feel like a break. What matters is how you feel afterwards."},
       {:chapter2, "Section 2", "#lake-route h3", "Notice your first response"},
       {:paragraph2, "Paragraph 2", "#lake-route p",
        "Temperament is one way to describe patterns in how you respond to the world. Think about what you notice first in a busy room. Is it the chance to talk to someone, the music, or the number of conversations happening at once?"},
       {:chapter3, "Section 3", "#lake-packing h3", "When quiet helps"},
       {:paragraph3, "Paragraph 3", "#lake-packing p",
        "If your morning was full of calls, another conversation at lunch might feel like work. Try a few minutes away from your screen before you decide what to do next. See whether you want company once the noise has settled."},
       {:image_3, "Photo 3", "[data-photo=\"3\"]", "conversation"},
       {:chapter4, "Section 4", "#lake-meeting h3", "When company helps"},
       {:paragraph4, "Paragraph 4", "#lake-meeting p",
        "On a day spent working alone, the opposite might be true. You may feel more like yourself after a chat with someone who makes you laugh. Even a voice note can give you that sense of connection."},
       {:chapter5, "Section 5", "#lake-pace h3", "Do you prefer a plan?"},
       {:paragraph5, "Paragraph 5", "#lake-pace p",
        "Some people relax as soon as they know what the evening holds. Others feel relieved when the calendar is empty. If you share your home, talk about which plans you’d like to settle early and where you’d prefer some room to decide later."},
       {:chapter6, "Section 6", "#lake-picnic h3", "Try two different breaks"},
       {:paragraph6, "Paragraph 6", "#lake-picnic p",
        "Choose two ordinary afternoons this week. On one, have your tea somewhere quiet. On the other, invite someone to join you. Afterwards, jot down how you feel and what the rest of your day looks like."},
       {:chapter7, "Section 7", "#lake-return h3", "Keep what works for you"},
       {:paragraph7, "Paragraph 7", "#lake-return p",
        "Look back at your notes. Did the kind of day you had make a difference? Let that guide your next choice. You can enjoy a lively lunch on Friday and still want a quiet Saturday at home."},
       {:cta1, "First CTA title", ".field-guide__actions section:first-child h3",
        "Your wellness rhythm"},
       {:pitch1, "First CTA body", ".field-guide__actions section:first-child p",
        "Explore temperament, meals, movement and rest over four weeks."},
       {:link1, "First action", ".field-guide__actions section:first-child a",
        "Explore the programme"},
       {:cta2, "Second CTA title", ".field-guide__actions section:last-child h3",
        "How do you recharge?"},
       {:pitch2, "Second CTA body", ".field-guide__actions section:last-child p",
        "Bring your questions to our next online conversation with Mia."},
       {:link2, "Second action", ".field-guide__actions section:last-child a",
        "View event details"}
     ]}
  ]

  alias NewYouWeb.FrameSets

  @frames @existing ++
            FrameSets.Navigation.frames() ++
            FrameSets.Discovery.frames() ++
            FrameSets.Programmes.frames() ++
            FrameSets.Events.frames() ++
            FrameSets.Participant.frames() ++
            FrameSets.Wellness.frames() ++
            FrameSets.Commerce.frames() ++ FrameSets.Support.frames()
  @pages [
    {:home, "Homepage", "Pages", "pause",
     ~w(announcement header_alpha victor romeo programme_cards november testimonial_carousel patel_cards questions alpha_email expanded_footer)a},
    {:programme_page, "Programme", "Pages", "journal",
     ~w(header_alpha programme_hero sticky_subnav programme_overview curriculum programme_schedule expert_intro ratings_reviews programme_comparison questions minimal_footer enrolment_bar)a},
    {:editorial_page, "Journal article", "Pages", "rest",
     ~w(header_charlie breadcrumbs patel_article related_content alpha_email expanded_footer)a},
    {:today, "Today", "Pages", "sunrise",
     ~w(header_delta participant_welcome plan_today continue_learning weekly_overview recommendations event_list progress mobile_dock)a},
    {:explore_page, "Explore", "Pages", "ridge",
     ~w(header_charlie search_results resources content_carousel expanded_footer)a},
    {:events_page, "Events", "Pages", "conversation",
     ~w(header_alpha event_cards event_detail speaker_carousel event_experience expanded_footer)a},
    {:checkout_page, "Checkout", "Pages", "peak", ~w(header_alpha checkout minimal_footer)a},
    {:wellness_page, "Wellness", "Pages", "wellness-bowl",
     ~w(header_delta daily_checkin meal_plan recipes workout guided_player mobile_dock)a},
    {:account_page, "My account", "Pages", "forest",
     ~w(header_delta account_overview preferences purchases subscription_management mobile_dock)a},
    {:journal_page, "Journal index", "Pages", "journal",
     ~w(header_charlie magazine archive alpha_split_email expanded_footer)a},
    {:progress_page, "My progress", "Pages", "class",
     ~w(header_delta programme_progress habits journal progress mobile_dock)a},
    {:community_page, "Our community", "Pages", "community",
     ~w(header_alpha trust_stats member_story partner_strip video_testimonials profile_golf contact_golf expanded_footer)a}
  ]
  @page_sections Map.new(@pages, fn {id, _, _, _, parts} -> {id, parts} end)
  @edges ~w(cover callout uniform testimonial_charlie alpha_email alpha_split_email north login_bravo reset_password_bravo lost_password_bravo success_bravo indigo image_juliet image_indigo hotel foxtrot footer_juliet contact_golf header_alpha header_bravo header_charlie header_delta announcement mobile_dock breadcrumbs sticky_subnav minimal_footer expanded_footer enrolment_bar)a

  @numbered_images Map.new(1..24, fn i -> {:"image_#{i}", :"alt_#{i}"} end)
  @image_fields Map.merge(@numbered_images, %{
                  image: :alt,
                  second_image: :second_alt,
                  third_image: :third_alt,
                  fourth_image: :fourth_alt,
                  fifth_image: :fifth_alt,
                  sixth_image: :sixth_alt,
                  seventh_image: :seventh_alt,
                  eighth_image: :eighth_alt
                })
  @long_fields [
    :intro,
    :body,
    :second_body,
    :third_body,
    :privacy,
    :paragraph1,
    :paragraph2,
    :paragraph3,
    :paragraph4,
    :paragraph5,
    :paragraph6,
    :paragraph7
  ]

  @sources Map.new(@frames, fn {id, _, _, _, _} ->
             path = Path.join(__DIR__, "frames/#{id}.html.heex")
             {id, File.read!(path)}
           end)

  def library(assigns) do
    assigns =
      assign(assigns,
        frames: @frames,
        catalog: @pages ++ @frames,
        photos: @photos,
        sources: @sources,
        images: @image_fields,
        long_fields: @long_fields
      )

    ~H"""
    <main
      id="design-system"
      class="ds-guide frames"
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames"
      phx-hook="FrameLibrary"
    >
      <header class="frames__mast">
        <h1><strong>NewYou</strong> Layout library</h1>
        <small>{length(@catalog) - length(@frames)} pages · {length(@frames)} layouts</small>
        <nav aria-label="Development tools" class="frames__links">
          <a href="/dev/dashboard"><.design_icon name="hero-arrow-left" size="sm" /> Dashboard</a>
          <a href="/dev/design-system">Design guide <.design_icon name="hero-book-open" size="sm" /></a>
        </nav>
      </header>
      <div class="frames__body">
        <aside class="frames__catalog">
          <input type="search" placeholder="Search layouts" aria-label="Search layouts" />
          <select aria-label="Category" data-category-filter>
            <option value="">All categories</option>
            <option :for={category <- Enum.uniq(Enum.map(@catalog, &elem(&1, 2)))}>{category}</option>
          </select>
          <nav aria-label="Layouts">
            <button
              :for={{id, name, category, thumb, _} <- @catalog}
              type="button"
              data-frame={id}
              data-category={category}
              aria-pressed={to_string(id == :home)}
            >
              <img src={"/images/guide/#{thumb}.jpg"} alt="" />
              <span><span data-label>{name}</span><small>{category}</small></span>
            </button>
          </nav>
          <p data-empty hidden role="status">No matching layouts. Try another search or category.</p>
        </aside>
        <div class="frames__workspace">
          <div class="frames__toolbar">
            <h2 data-name>Homepage</h2>
            <div class="frames__sizes" role="group" aria-label="Preview width">
              <button
                :for={
                  {label, icon, width} <- [
                    {"Phone", "hero-device-phone-mobile", "phone"},
                    {"Tablet", "hero-device-tablet", "tablet"},
                    {"Desktop", "hero-computer-desktop", "desktop"}
                  ]
                }
                title={label}
                aria-label={label}
                aria-pressed={to_string(width == "desktop")}
                data-width={width}
              >
                <.design_icon name={icon} />
              </button>
            </div>
            <button
              data-dark
              aria-pressed="false"
              aria-label="Dark background"
              title="Dark background"
            ><.design_icon name="hero-moon" /></button>
            <button class="frames__copy" data-copy><.design_icon
              name="hero-clipboard-document"
              size="sm"
            /> Copy HEEx</button>
          </div>
          <div class="frames__stage" data-size="desktop">
            <iframe title="Layout preview" allowfullscreen src="/dev/frames/preview"></iframe>
          </div>
          <div class="frames__subbar">
            <a
              href="/dev/frames/preview#home"
              class="site-link"
              target="_blank"
              rel="noopener"
              data-open
            >Open full preview</a>
            <span data-dimensions></span><span role="status" data-status></span>
          </div>
          <div class="frames__tools">
            <h3>Edit example</h3>
            <select data-part aria-label="Section to edit" hidden></select>
            <button data-reset>Reset</button>
          </div>
          <div :for={{id, _, _, _, fields} <- @frames} data-editor={id} hidden={id != :cover}>
            <p :if={id in [:jakarta_testimonials, :golf, :testimonial_charlie]} class="frames__note">
              Stock portraits illustrate fictional quotes and ratings. Replace them before publishing.
            </p>
            <p :if={id in [:alpha_email, :alpha_split_email]} class="frames__note">
              Preview only. Connect a signup handler and replace the privacy note before publishing.
            </p>
            <p :if={id in [:echo, :pricing_charlie]} class="frames__note">
              Sample prices only. Replace the example links with plan destinations.
            </p>
            <p
              :if={id in [:contact_golf, :footer_juliet, :success_bravo, :profile_golf]}
              class="frames__note"
            >
              Sample links and forms. Replace social destinations and connect submission handlers before publishing.
            </p>
            <p :if={fields == []}>Customise the links in the HEEx below.</p>
            <div class="frames__fields">
              <label :for={{key, label, selector, value} <- fields}>
                {label}
                <select
                  :if={Map.has_key?(@images, key)}
                  name={key}
                  data-target={selector}
                >
                  <option
                    :for={{photo, alt} <- @photos}
                    value={"/images/guide/#{photo}.jpg"}
                    data-alt={alt}
                    selected={photo == value}
                  >
                    {alt}
                  </option>
                </select>
                <textarea :if={key in @long_fields} name={key} data-target={selector} rows="3">{value}</textarea>
                <input
                  :if={!Map.has_key?(@images, key) and key not in @long_fields}
                  name={key}
                  data-target={selector}
                  value={value}
                />
              </label>
            </div>
            <pre hidden data-template>{@sources[id]}</pre>
          </div>
          <details class="frames__source">
            <summary>HEEx source</summary>
            <p>
              Import Section, PhotoSections, Card, Link, FrameSections and Icon from NewYouWeb.Components.Design in the calling module.
            </p>
            <pre><code></code></pre>
          </details>
          <p class="frames__note">
            Edits stay in this tab. Replace the example IDs and link targets when you reuse a layout.
          </p>
        </div>
      </div>
    </main>
    """
  end

  def preview(assigns) do
    assigns =
      assign(assigns, frames: @frames, edges: @edges, pages: Jason.encode!(@page_sections))

    ~H"""
    <main
      id="design-system"
      class="ds-guide frame-preview"
      phx-hook="FramePreview"
      data-pages={@pages}
      data-live-socket="/dev/design-system/live"
      data-live-url="/dev/frames/preview"
    >
      <div
        :for={{id, _, _, _, fields} <- @frames}
        id={"frame-#{id}"}
        class="site-section"
        data-edge={id in @edges}
        data-example={id}
        hidden
      >
        {apply(__MODULE__, id, [example_values(fields)])}
      </div>
    </main>
    """
  end

  defp example_values(fields) do
    Enum.reduce(fields, %{}, fn {key, _, _, value}, values ->
      case Map.fetch(@image_fields, key) do
        {:ok, alt_key} ->
          {_, alt} = List.keyfind(@photos, value, 0)
          values |> Map.put(key, "/images/guide/#{value}.jpg") |> Map.put(alt_key, alt)

        :error ->
          Map.put(values, key, value)
      end
    end)
  end
end
