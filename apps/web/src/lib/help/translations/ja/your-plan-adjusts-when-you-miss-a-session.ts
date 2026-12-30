import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'セッションを逃すとプランが調整されます',
	summary: 'Proなら、ポイント練習やロング走、または数日続けて休んだときにプランが次のランを自動で変更し、元の週にはいつでも戻せます。',
	sections: [
		{
			heading: 'できること',
			blocks: [
				{
					type: 'p',
					text: '予定どおりにいかないこともあります。ポイント練習やロング走、または数日続けて休んだとき、Threkirは次のランをどうすべきかを計算し、Proなら自動で変更します。タップは不要です。',
				},
				{
					type: 'p',
					text: '変更のあと、プランには何がなぜ変わったのかが表示されます。',
				},
			],
		},
		{
			heading: 'きっかけになること',
			blocks: [
				{
					type: 'list',
					items: [
						'テンポ走やインターバル走などのポイント練習を休んだとき。',
						'ロング走を逃したとき。',
						'何日か続けて逃したとき。',
						'1週間以上休んだあとに戻り、プランをそのままにすると選んだとき。',
					],
				},
				{
					type: 'p',
					text: 'Threkirはプランを開いたときに確認します。そのため、変更はランを休んだ瞬間ではなく、次にプランを見たときに表示されます。休んだイージーランはそのまま見送られ、変更は行われません。',
				},
			],
		},
		{
			heading: '決してしないこと',
			blocks: [
				{
					type: 'list',
					items: [
						'その週にもともとあった量より多く走らせることはありません。',
						'レース日を動かすことはありません。',
						'テーパリング（レース前の軽めの週）とレース週には手を加えません。',
						'すでに過ぎた日は変更しません。',
						'コーチが割り当てたプランを、コーチに知らせずに変更することはありません。',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'セッションは同じ週の別の日に移る、短くなる、またはなくなることがあります。別の週に移ることはありません。',
				},
			],
		},
		{
			heading: '元の週を残す',
			blocks: [
				{
					type: 'p',
					text: '週を元のままにしたい場合は、変更が表示されている場所で元の週のままにするを選びます。セッションは以前の曜日と距離に戻ります。ただし、すでに走ったもの、スキップしたもの、その後に変更したもの、日付が過ぎたものはそのままです。',
				},
				{
					type: 'p',
					text: 'Proが終了したあとでも行えます。',
				},
			],
		},
		{
			heading: 'Proと無料',
			blocks: [
				{
					type: 'p',
					text: 'トレーニングプランは無料です。逃したロング走の埋め合わせなど、自分で承認する提案も無料です。',
				},
				{
					type: 'p',
					text: 'プランが自動で調整されるのはProの機能です。Proがない場合、プランはそのままで、Proなら何を変更したかをThrekirがお知らせします。',
				},
				{
					type: 'p',
					text: '[[guide:what-pro-includes|Proに含まれるもの]]を見るか、[[route:/settings/upgrade|Proとサポート]]を開いてください。',
				},
			],
		},
	],
	sources: {
		title: 'ae4fc384b8f29add',
		summary: 'd1b5b6b9db2c7ce1',
		's0.heading': 'c74ea9dc9cd25b58',
		's0.b0': '4d4d13be2e6dffff',
		's0.b1': 'e2b30616edcb28af',
		's1.heading': 'dc120e888b431427',
		's1.b0.i0': '04ca151eb4dfbf1e',
		's1.b0.i1': 'ead84f4fb757ca0f',
		's1.b0.i2': '87f21dd47387bac3',
		's1.b0.i3': 'af9ec0cba838f655',
		's1.b1': '0d3676720732af06',
		's2.heading': 'f19b41939205e435',
		's2.b0.i0': 'b3b37b02fd467db1',
		's2.b0.i1': '7f71eafa5764e403',
		's2.b0.i2': '6767bf794aa65911',
		's2.b0.i3': 'ee4547b1c01ff4ac',
		's2.b0.i4': 'efc1a021e7c35afa',
		's2.b1': 'f14c71a464d168d2',
		's3.heading': 'a8db4341666c40cf',
		's3.b0': '26badcfd4e55dca1',
		's3.b1': '7b923dab4d8124c3',
		's4.heading': '9908f65db822f658',
		's4.b0': '753bb2790000e857',
		's4.b1': 'fc3fed34c71d7381',
		's4.b2': '7f7d781c63c0ddd8',
	},
};
