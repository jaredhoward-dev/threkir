import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'Seu plano se ajusta quando você perde um treino',
	summary: 'Com o Pro, seu plano de treino muda o resto da semana para você quando você perde um treino, e você sempre pode manter a semana original.',
	sections: [
		{
			heading: 'O que ele faz',
			blocks: [
				{
					type: 'p',
					text: 'Às vezes a vida atrapalha um plano. Quando você perde um treino, o Threkir calcula como o resto daquela semana deve ficar e, com o Pro, muda para você. Você não precisa tocar em nada.',
				},
				{
					type: 'p',
					text: 'Depois de uma mudança, seu plano mostra o que mudou e por quê.',
				},
			],
		},
		{
			heading: 'O que dispara o ajuste',
			blocks: [
				{
					type: 'list',
					items: [
						'Você perde um treino.',
						'Você perde um longão.',
						'Você perde vários dias seguidos.',
						'Você volta depois de pausar seu plano.',
					],
				},
				{
					type: 'p',
					text: 'O Threkir verifica quando você abre o app, então a mudança aparece na próxima vez que você olhar, e não no momento em que perde um treino.',
				},
			],
		},
		{
			heading: 'O que ele nunca faz',
			blocks: [
				{
					type: 'list',
					items: [
						'Nunca pede mais corrida do que a semana tinha antes da mudança.',
						'Nunca muda o dia da sua prova.',
						'Nunca mexe no polimento, as semanas mais leves antes da prova, nem na semana da prova.',
						'Nunca muda dias que já passaram.',
						'Nunca muda um plano atribuído pelo seu treinador.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Um treino pode ir para outro dia da mesma semana, ficar mais curto ou ser retirado. Nada vai para outra semana.',
				},
			],
		},
		{
			heading: 'Manter a semana original',
			blocks: [
				{
					type: 'p',
					text: 'Se você preferir a semana como estava, escolha manter a semana original onde a mudança é mostrada. Seus treinos voltam aos dias e às distâncias de antes.',
				},
				{
					type: 'p',
					text: 'Você pode fazer isso mesmo depois que seu Pro terminar.',
				},
			],
		},
		{
			heading: 'Pro e grátis',
			blocks: [
				{
					type: 'p',
					text: 'Seu plano de treino é grátis. As sugestões que você mesmo aceita também são, como compensar um longão perdido.',
				},
				{
					type: 'p',
					text: 'O plano se ajustar sozinho faz parte do Pro. Sem o Pro, seu plano fica como está, e o Threkir diz o que o Pro teria mudado.',
				},
				{
					type: 'p',
					text: 'Veja [[guide:what-pro-includes|O que o Pro inclui]] ou abra [[route:/settings/upgrade|Pro e apoio]].',
				},
			],
		},
	],
	sources: {
		title: 'ae4fc384b8f29add',
		summary: 'a796a6cf13c6c812',
		's0.heading': 'c74ea9dc9cd25b58',
		's0.b0': '370ff1b65c9ab4e4',
		's0.b1': 'e2b30616edcb28af',
		's1.heading': 'dc120e888b431427',
		's1.b0.i0': 'c74616d92431287d',
		's1.b0.i1': 'ead84f4fb757ca0f',
		's1.b0.i2': '87f21dd47387bac3',
		's1.b0.i3': '178797b0572d489f',
		's1.b1': 'b826c9537d5d35c8',
		's2.heading': 'f19b41939205e435',
		's2.b0.i0': 'b3b37b02fd467db1',
		's2.b0.i1': '7f71eafa5764e403',
		's2.b0.i2': '6767bf794aa65911',
		's2.b0.i3': 'ee4547b1c01ff4ac',
		's2.b0.i4': '6b3012426d36b6de',
		's2.b1': 'f14c71a464d168d2',
		's3.heading': 'a8db4341666c40cf',
		's3.b0': 'a832dce625cb2bde',
		's3.b1': '7b923dab4d8124c3',
		's4.heading': '9908f65db822f658',
		's4.b0': '753bb2790000e857',
		's4.b1': 'fc3fed34c71d7381',
		's4.b2': '7f7d781c63c0ddd8',
	},
};
